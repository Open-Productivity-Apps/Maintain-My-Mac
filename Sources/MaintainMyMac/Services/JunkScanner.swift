import Foundation
import SwiftUI
import AppKit

/// Finds system junk: things macOS and apps regenerate on their own, plus a few
/// space hogs (device backups, Xcode archives) that are listed but left unticked.
enum JunkScanner {

    private static var home: URL { FileOps.home }
    private static var lib: URL { FileOps.library }

    /// Cache folders that belong to iCloud/sync daemons: clearing them forces a full re-sync.
    private static let cacheDenyList: Set<String> = [
        "com.apple.bird", "CloudKit", "com.apple.cloudd", "com.apple.HomeKit", "com.apple.homed",
        "com.apple.ap.adprivacyd", "com.apple.containermanagerd", "FamilyCircle", "com.apple.passd",
        "app.maintainmymac"
    ]

    /// Package-manager caches, measured as their own group (and excluded from "User caches").
    private static let packageCaches: [(path: String, name: String, selected: Bool)] = [
        ("Library/Caches/Homebrew", "Homebrew downloads", true),
        ("Library/Caches/pip", "pip", true),
        ("Library/Caches/go-build", "Go build cache", true),
        ("Library/Caches/Yarn", "Yarn", true),
        ("Library/Caches/CocoaPods", "CocoaPods", true),
        ("Library/Caches/ms-playwright", "Playwright browsers", false),
        ("Library/Caches/node-gyp", "node-gyp headers", true),
        ("Library/pnpm/store", "pnpm store", true),
        (".npm/_cacache", "npm", true),
        (".gradle/caches", "Gradle", true),
        (".cargo/registry/cache", "Cargo registry", true),
        (".bun/install/cache", "Bun", true)
    ]

    static func scan(progress: @escaping @Sendable (String) -> Void) -> [CleanGroup] {
        let fda = PermissionsManager.hasFullDiskAccess()
        var groups: [CleanGroup] = []

        progress("user caches")
        groups.append(group(id: "caches", title: "User Caches",
                            subtitle: "Temporary data apps rebuild when needed",
                            icon: "shippingbox.fill", tint: Theme.cachesColor,
                            items: userCaches()))

        progress("logs")
        groups.append(group(id: "logs", title: "Logs & Crash Reports",
                            subtitle: "Diagnostic records apps write as they run",
                            icon: "doc.text.fill", tint: Theme.systemColor,
                            items: children(of: lib.appendingPathComponent("Logs"), selected: true)))

        progress("developer junk")
        groups.append(group(id: "developer", title: "Developer Junk",
                            subtitle: "Xcode build products, device support and simulators",
                            icon: "hammer.fill", tint: Theme.developerColor,
                            items: developerItems()))

        progress("package caches")
        groups.append(group(id: "packages", title: "Package Caches",
                            subtitle: "Downloads kept by Homebrew, npm, pip, Cargo and friends",
                            icon: "cube.box.fill", tint: Theme.appsColor,
                            items: packageItems()))

        progress("saved app state")
        groups.append(group(id: "state", title: "Saved Window State",
                            subtitle: "Window positions apps restore at launch",
                            icon: "macwindow.on.rectangle", tint: Theme.downloadsColor,
                            items: children(of: lib.appendingPathComponent("Saved Application State"), selected: true)))

        progress("mail attachments")
        var mail = group(id: "mail", title: "Mail Downloads",
                         subtitle: "Copies of attachments you opened in Mail",
                         icon: "paperclip", tint: Theme.mediaColor,
                         items: fda ? children(of: lib.appendingPathComponent("Containers/com.apple.mail/Data/Library/Mail Downloads"), selected: true) : [])
        if !fda { mail.unavailableReason = "Needs Full Disk Access to read Mail's folder." }
        mail.blockingBundleIDs = ["com.apple.mail"]; mail.blockingAppName = "Mail"
        groups.append(mail)

        progress("device updates")
        let updateDirs = ["iPhone Software Updates", "iPad Software Updates", "iPod Software Updates"]
            .map { lib.appendingPathComponent("iTunes/\($0)") }
        groups.append(group(id: "ipsw", title: "Device Software Updates",
                            subtitle: "Downloaded iPhone and iPad firmware files",
                            icon: "iphone.gen3", tint: Theme.accent,
                            items: updateDirs.flatMap { children(of: $0, selected: true) }))

        progress("device backups")
        var backups = group(id: "backups", title: "iOS Device Backups",
                            subtitle: "Full backups of your iPhone or iPad — review before removing",
                            icon: "externaldrive.fill.badge.timemachine", tint: Theme.pressureYellow,
                            items: fda ? deviceBackups() : [])
        if !fda { backups.unavailableReason = "Needs Full Disk Access to read device backups." }
        groups.append(backups)

        progress("broken preferences")
        groups.append(group(id: "prefs", title: "Broken Preferences",
                            subtitle: "Settings files that are damaged and can't be read",
                            icon: "exclamationmark.triangle.fill", tint: Theme.pressureRed,
                            items: brokenPreferences()))

        progress("Trash")
        var trash = group(id: "trash", title: "Trash",
                          subtitle: "Items in the Trash on this Mac and connected drives",
                          icon: "trash.fill", tint: Theme.trashColor,
                          items: trashItems())
        if trash.items.isEmpty && !fda { trash.unavailableReason = "Needs Full Disk Access to measure the Trash." }
        groups.append(trash)

        return groups
    }

    // MARK: - Groups

    private static func group(id: String, title: String, subtitle: String, icon: String,
                              tint: Color, items: [CleanItem]) -> CleanGroup {
        CleanGroup(id: id, title: title, subtitle: subtitle, icon: icon, tint: tint,
                   items: items.filter { $0.size > 0 }.sorted { $0.size > $1.size })
    }

    /// Each child of `dir` as one item, measured concurrently.
    static func children(of dir: URL, selected: Bool, action: CleanAction = .delete,
                         exclude: Set<String> = []) -> [CleanItem] {
        let urls = FileOps.children(dir).filter { !exclude.contains($0.lastPathComponent) && $0.lastPathComponent != ".DS_Store" }
        return measure(urls) { url, size in
            CleanItem(id: url.path, name: displayName(url), detail: url.path, urls: [url],
                      size: size, selected: selected, action: action)
        }
    }

    /// Measures URLs concurrently and builds items from them.
    static func measure(_ urls: [URL], make: (URL, Int64) -> CleanItem?) -> [CleanItem] {
        var sizes = [Int64](repeating: 0, count: urls.count)
        sizes.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: urls.count) { i in buf[i] = FileOps.size(urls[i]) }
        }
        return zip(urls, sizes).compactMap { make($0, $1) }
    }

    /// "com.google.Chrome" → "Google Chrome" when an app is installed for that id.
    static func displayName(_ url: URL) -> String {
        let raw = url.lastPathComponent
        let base = raw.replacingOccurrences(of: ".savedState", with: "")
        if base.split(separator: ".").count >= 3,
           let appURL = NSWorkspaceCache.appURL(for: base) {
            return appURL.deletingPathExtension().lastPathComponent
        }
        return raw
    }

    private static func userCaches() -> [CleanItem] {
        let claimed = Set(packageCaches.filter { $0.path.hasPrefix("Library/Caches/") }
            .map { String($0.path.dropFirst("Library/Caches/".count)) })
        // Very large caches are usually downloaded content (game data, models, offline maps):
        // list them, but leave them unticked — re-downloading tens of GB is not "free".
        return children(of: lib.appendingPathComponent("Caches"), selected: true,
                        exclude: cacheDenyList.union(claimed)).map { item in
            guard item.size > 5 * 1024 * 1024 * 1024 else { return item }
            var copy = item
            copy.selected = false
            copy.caution = "Large — slow to rebuild"
            return copy
        }
    }

    private static func developerItems() -> [CleanItem] {
        let dev = lib.appendingPathComponent("Developer")
        let candidates: [(String, String, Bool, String?)] = [
            ("Xcode/DerivedData", "Derived Data", true, nil),
            ("Xcode/iOS DeviceSupport", "iOS Device Support", true, nil),
            ("Xcode/watchOS DeviceSupport", "watchOS Device Support", true, nil),
            ("Xcode/tvOS DeviceSupport", "tvOS Device Support", true, nil),
            ("Xcode/UserData/Previews", "SwiftUI Previews", true, nil),
            ("CoreSimulator/Caches", "Simulator Caches", true, nil),
            ("Xcode/Archives", "Archives", false, "Needed to symbolicate crash reports"),
            ("Xcode/Products", "Built Products", true, nil),
            ("CoreSimulator/Devices", "Simulator Devices", false, "Removes all simulators and their data")
        ]
        let urls = candidates.map { dev.appendingPathComponent($0.0) }
        return measure(urls) { url, size in
            guard let c = candidates.first(where: { dev.appendingPathComponent($0.0) == url }) else { return nil }
            return CleanItem(id: url.path, name: c.1, detail: url.path, urls: [url], size: size,
                             selected: c.2, caution: c.3)
        }
    }

    private static func packageItems() -> [CleanItem] {
        let urls = packageCaches.map { home.appendingPathComponent($0.path) }
        return measure(urls) { url, size in
            guard let c = packageCaches.first(where: { home.appendingPathComponent($0.path) == url }) else { return nil }
            return CleanItem(id: url.path, name: c.name, detail: url.path, urls: [url], size: size,
                             selected: c.selected, caution: c.selected ? nil : "Large re-download")
        }
    }

    private static func deviceBackups() -> [CleanItem] {
        let dir = lib.appendingPathComponent("Application Support/MobileSync/Backup")
        return measure(FileOps.children(dir, skipHidden: true)) { url, size in
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
            let device = (info?["Device Name"] as? String) ?? url.lastPathComponent
            let date = info?["Last Backup Date"] as? Date
            return CleanItem(id: url.path, name: device,
                             detail: date.map { "Backed up \(Format.relativeDate($0))" } ?? url.path,
                             urls: [url], size: size, selected: false, action: .trash,
                             caution: "Only copy of this device's data?")
        }
    }

    private static func brokenPreferences() -> [CleanItem] {
        let dir = lib.appendingPathComponent("Preferences")
        var items: [CleanItem] = []
        for url in FileOps.children(dir, skipHidden: true) where url.pathExtension == "plist" {
            guard let data = try? Data(contentsOf: url) else { continue }
            if data.isEmpty || (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil {
                items.append(CleanItem(id: url.path, name: url.lastPathComponent, detail: url.path,
                                       urls: [url], size: max(Int64(data.count), 4096),
                                       selected: true, action: .trash))
            }
        }
        return items
    }

    private static func trashItems() -> [CleanItem] {
        var urls = FileOps.children(home.appendingPathComponent(".Trash"))
        let uid = getuid()
        for vol in FileOps.children(URL(fileURLWithPath: "/Volumes"), skipHidden: true) {
            urls += FileOps.children(vol.appendingPathComponent(".Trashes/\(uid)"))
        }
        urls.removeAll { $0.lastPathComponent == ".DS_Store" }
        return measure(urls) { url, size in
            CleanItem(id: url.path, name: url.lastPathComponent, detail: url.deletingLastPathComponent().path,
                      urls: [url], size: size, selected: true)
        }
    }
}

/// Bundle-id → app lookups through Launch Services, memoised (they're asked for repeatedly).
enum NSWorkspaceCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: URL?] = [:]

    static func appURL(for bundleID: String) -> URL? {
        lock.lock()
        if let hit = cache[bundleID] { lock.unlock(); return hit }
        lock.unlock()
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        lock.lock(); cache[bundleID] = url; lock.unlock()
        return url
    }

    static func reset() { lock.lock(); cache.removeAll(); lock.unlock() }
}
