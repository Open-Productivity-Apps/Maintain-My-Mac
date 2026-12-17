import Foundation
import AppKit
import ServiceManagement

/// Enumerates things that start automatically: Launch Agents (per-user & global)
/// and Launch Daemons. Toggling user agents is done in place; system items require
/// admin rights and are surfaced read-only with a note.
enum LoginItemsManager {

    private struct Location { let dir: URL; let kind: LoginItemKind; let scope: String; let writable: Bool }

    private static func locations() -> [Location] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            Location(dir: home.appendingPathComponent("Library/LaunchAgents"), kind: .launchAgent, scope: "User", writable: true),
            Location(dir: URL(fileURLWithPath: "/Library/LaunchAgents"), kind: .launchAgent, scope: "System", writable: false),
            Location(dir: URL(fileURLWithPath: "/Library/LaunchDaemons"), kind: .launchDaemon, scope: "System", writable: false)
        ]
    }

    /// Which app a launch agent or daemon belongs to. In order: the app it names itself (apps that
    /// register through macOS's login items API list it), an app it lives inside, then an installed
    /// app from the same developer (com.cleverfiles.cfbackd → Disk Drill), then its own helper app.
    static func owner(label: String, program: String?, plist: [String: Any], apps: [InstalledApp]) -> (name: String, path: String)? {
        func name(_ url: URL) -> String {
            FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        var ids: [String] = []
        if let one = plist["AssociatedBundleIdentifiers"] as? String { ids = [one] }
        if let many = plist["AssociatedBundleIdentifiers"] as? [String] { ids = many }
        for id in ids {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return (name(url), url.path) }
        }
        let helper: URL? = program.flatMap { p in p.range(of: ".app/").map { URL(fileURLWithPath: String(p[..<$0.lowerBound]) + ".app") } }
        if let helper, helper.path.hasPrefix("/Applications/") || helper.path.contains("/Applications/") {
            // The outermost app in the path is the product: Foo.app/Contents/Library/Helper.app → Foo.
            let outer = helper.path.components(separatedBy: ".app/").first.map { URL(fileURLWithPath: $0 + ".app") } ?? helper
            return (name(outer), outer.path)
        }
        let vendor = label.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
        if vendor.contains(".") {
            let mine = apps.filter { ($0.bundleID ?? "").lowercased().hasPrefix(vendor + ".") }
            if let app = mine.max(by: { $0.sizeBytes < $1.sizeBytes }) { return (app.name, app.path.path) }
        }
        if let helper { return (name(helper), helper.path) }
        return nil
    }

    static func scan() -> [LoginItem] {
        let fm = FileManager.default
        var items: [LoginItem] = []
        let apps = AppManager.quickList()
        for loc in locations() {
            guard let files = try? fm.contentsOfDirectory(at: loc.dir,
                                                          includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in files where url.pathExtension == "plist" {
                guard let dict = NSDictionary(contentsOf: url) as? [String: Any] else { continue }
                let label = (dict["Label"] as? String) ?? url.deletingPathExtension().lastPathComponent
                let program = (dict["Program"] as? String)
                    ?? (dict["ProgramArguments"] as? [String])?.first
                let disabled = (dict["Disabled"] as? Bool) ?? false
                var item = LoginItem(label: label, program: program, sourcePath: url.path,
                                     kind: loc.kind, enabled: !disabled, scope: loc.scope,
                                     isApple: label.hasPrefix("com.apple."))
                if !item.isApple, let owner = owner(label: label, program: program, plist: dict, apps: apps) {
                    item.ownerName = owner.name
                    item.ownerPath = owner.path
                }
                items.append(item)
            }
        }
        return items.sorted { ($0.isApple ? 1 : 0, $0.label) < ($1.isApple ? 1 : 0, $1.label) }
    }

    enum ToggleError: LocalizedError {
        case readOnly, failed(String)
        var errorDescription: String? {
            switch self {
            case .readOnly: return "This is a system item. Toggle it in System Settings ▸ General ▸ Login Items, or with admin rights."
            case .failed(let m): return m
            }
        }
    }

    /// Enable/disable a user launch agent by writing its `Disabled` key and (best-effort)
    /// telling launchd. System items are not modified here.
    static func setEnabled(_ enabled: Bool, item: LoginItem) throws {
        guard item.scope == "User", let path = item.sourcePath else { throw ToggleError.readOnly }
        let url = URL(fileURLWithPath: path)
        guard var dict = NSMutableDictionary(contentsOf: url) as? [String: Any] else {
            throw ToggleError.failed("Couldn't read \(url.lastPathComponent).")
        }
        dict["Disabled"] = !enabled
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: url)
        } catch {
            throw ToggleError.failed(error.localizedDescription)
        }
        // Best-effort live (un)load; ignore failures since the Disabled key already persists.
        let uid = getuid()
        if enabled {
            _ = Shell.run("/bin/launchctl", ["enable", "gui/\(uid)/\(item.label)"])
            _ = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", path])
        } else {
            _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)/\(item.label)"])
            _ = Shell.run("/bin/launchctl", ["disable", "gui/\(uid)/\(item.label)"])
        }
    }

    /// Removes a user launch agent entirely (unloads it and moves its plist to the Trash).
    static func remove(_ item: LoginItem) throws {
        guard item.scope == "User", let path = item.sourcePath else { throw ToggleError.readOnly }
        let url = URL(fileURLWithPath: path)
        let uid = getuid()
        _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)/\(item.label)"])
        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        catch { throw ToggleError.failed(error.localizedDescription) }
    }

    // MARK: - Bulk actions

    /// Items a bulk action may touch: never Apple's own, and only launch agents and daemons
    /// (apps in Login Items are managed by macOS in System Settings › General › Login Items).
    static func bulkEligible(_ items: [LoginItem]) -> [LoginItem] {
        items.filter { !$0.isApple && $0.kind != .loginItem && $0.sourcePath != nil }
    }

    /// Turns startup items on or off together. Your own items change right away; items installed
    /// for all users change in one batch after a single administrator prompt.
    static func setEnabled(_ enabled: Bool, items: [LoginItem]) -> (changed: Int, error: String?) {
        let uid = getuid()
        var changed = 0
        var script: [String] = ["set -e"]
        var adminCount = 0
        for item in bulkEligible(items) where item.enabled != enabled {
            guard let plist = item.sourcePath else { continue }
            if item.scope == "User" {
                if (try? setEnabled(enabled, item: item)) != nil { changed += 1 }
                continue
            }
            let target = (item.kind == .launchDaemon ? "system" : "gui/\(uid)") + "/" + item.label
            let domain = item.kind == .launchDaemon ? "system" : "gui/\(uid)"
            script.append("/usr/bin/plutil -replace Disabled -bool \(enabled ? "NO" : "YES") \(Shell.quote(plist))")
            if enabled {
                script.append("/bin/launchctl enable \(Shell.quote(target)) 2>/dev/null || true")
                script.append("/bin/launchctl bootstrap \(domain) \(Shell.quote(plist)) 2>/dev/null || true")
            } else {
                script.append("/bin/launchctl bootout \(Shell.quote(target)) 2>/dev/null || true")
                script.append("/bin/launchctl disable \(Shell.quote(target)) 2>/dev/null || true")
            }
            adminCount += 1
        }
        guard adminCount > 0 else { return (changed, nil) }
        let out = Shell.runAsAdmin(script.joined(separator: "; "),
                                   prompt: "Maintain My Mac needs your password to \(enabled ? "turn on" : "turn off") startup items installed for all users.")
        if out.ok { return (changed + adminCount, nil) }
        return (changed, out.cancelled ? "Cancelled: items installed for all users were left as they were."
                                       : out.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Unloads startup items and moves their files to the Trash (restorable from there).
    static func remove(_ items: [LoginItem]) -> (removed: Int, error: String?) {
        let uid = getuid()
        let trash = FileOps.home.appendingPathComponent(".Trash").path
        var removed = 0
        var script: [String] = []
        for item in bulkEligible(items) {
            guard let plist = item.sourcePath else { continue }
            if item.scope == "User" {
                if (try? remove(item)) != nil { removed += 1 }
                continue
            }
            let target = (item.kind == .launchDaemon ? "system" : "gui/\(uid)") + "/" + item.label
            script.append("/bin/launchctl bootout \(Shell.quote(target)) 2>/dev/null || true")
            script.append("/bin/mv \(Shell.quote(plist)) \(Shell.quote(trash + "/" + item.label + " " + String(Int(Date().timeIntervalSince1970)) + ".plist"))")
        }
        guard !script.isEmpty else { return (removed, nil) }
        let count = script.count / 2
        let out = Shell.runAsAdmin(script.joined(separator: "; "),
                                   prompt: "Maintain My Mac needs your password to remove startup items installed for all users.")
        if out.ok { return (removed + count, nil) }
        return (removed, out.cancelled ? "Cancelled: items installed for all users were left in place."
                                       : out.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - This app's own "open at login"

    static var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Registered, but waiting for the user to allow it in System Settings › Login Items.
    static var launchAtLoginNeedsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    static func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
