import Foundation
import AppKit
import CoreServices

/// Enumerates installed applications, their on-disk size and last-used date,
/// and handles uninstalling (app bundle + associated support files → Trash).
enum AppManager {

    private static let searchDirs: [(URL, Bool)] = {
        let fm = FileManager.default
        var dirs: [(URL, Bool)] = [
            (URL(fileURLWithPath: "/Applications"), false),
            (fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), false),
            (URL(fileURLWithPath: "/System/Applications"), true)
        ]
        dirs.append((URL(fileURLWithPath: "/Applications/Utilities"), false))
        return dirs
    }()

    static func scan(isCancelled: () -> Bool = { false }) -> [InstalledApp] {
        let fm = FileManager.default
        var apps: [InstalledApp] = []
        var seen = Set<String>()

        for (dir, isSystem) in searchDirs {
            guard let contents = try? fm.contentsOfDirectory(at: dir,
                                                             includingPropertiesForKeys: nil,
                                                             options: [.skipsHiddenFiles]) else { continue }
            for url in contents where url.pathExtension == "app" {
                if isCancelled() { break }
                guard !seen.contains(url.path) else { continue }
                seen.insert(url.path)

                let bundle = Bundle(url: url)
                let bundleID = bundle?.bundleIdentifier
                let name = (bundle?.infoDictionary?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let size = StorageScanner.directorySize(at: url, isCancelled: isCancelled)
                let lastUsed = lastUsedDate(url) ?? modifiedDate(url)

                apps.append(InstalledApp(name: name, bundleID: bundleID, path: url,
                                         sizeBytes: size, lastUsed: lastUsed,
                                         isSystem: isSystem, iconPath: url.path))
            }
        }
        return apps.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// Installed apps without measuring them — for lookups that only need bundle ids.
    static func quickList() -> [InstalledApp] {
        var out: [InstalledApp] = []
        for (dir, isSystem) in searchDirs {
            for url in FileOps.children(dir, skipHidden: true) where url.pathExtension == "app" {
                out.append(InstalledApp(name: url.deletingPathExtension().lastPathComponent,
                                        bundleID: Bundle(url: url)?.bundleIdentifier, path: url,
                                        sizeBytes: 0, lastUsed: nil, isSystem: isSystem, iconPath: url.path))
            }
        }
        return out
    }

    /// Spotlight's "last used" date — what the App manager sorts unused apps by.
    static func lastUsedDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    private static func modifiedDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Support files an app leaves around the system, keyed off its bundle id and name.
    static func leftovers(for app: InstalledApp) -> [UserFile] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var candidates: [URL] = []

        let lib = home.appendingPathComponent("Library")
        let bundleID = app.bundleID

        // Bundle-id based locations.
        if let bundleID {
            candidates += [
                lib.appendingPathComponent("Application Support/\(bundleID)"),
                lib.appendingPathComponent("Caches/\(bundleID)"),
                lib.appendingPathComponent("Preferences/\(bundleID).plist"),
                lib.appendingPathComponent("Containers/\(bundleID)"),
                lib.appendingPathComponent("Logs/\(bundleID)"),
                lib.appendingPathComponent("HTTPStorages/\(bundleID)"),
                lib.appendingPathComponent("Saved Application State/\(bundleID).savedState"),
                lib.appendingPathComponent("WebKit/\(bundleID)")
            ]
        }
        // Name based locations (many apps use their display name).
        candidates += [
            lib.appendingPathComponent("Application Support/\(app.name)"),
            lib.appendingPathComponent("Caches/\(app.name)"),
            lib.appendingPathComponent("Logs/\(app.name)")
        ]

        var results: [UserFile] = []
        var seen = Set<String>()
        for url in candidates where fm.fileExists(atPath: url.path) && !seen.contains(url.path) {
            seen.insert(url.path)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let size = StorageScanner.directorySize(at: url)
            results.append(UserFile(url: url, name: url.lastPathComponent, sizeBytes: size,
                                    modified: modifiedDate(url), isDirectory: isDir.boolValue,
                                    category: .caches))
        }
        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// Moves the app (and optionally its leftovers) to the Trash.
    @discardableResult
    static func uninstall(_ app: InstalledApp, leftovers: [UserFile]) throws -> [URL] {
        let fm = FileManager.default
        var trashed: [URL] = []
        do {
            try fm.trashItem(at: app.path, resultingItemURL: nil)
        } catch {
            throw UninstallError.classify(error, app: app)
        }
        trashed.append(app.path)
        for file in leftovers {
            do {
                try fm.trashItem(at: file.url, resultingItemURL: nil)
                trashed.append(file.url)
            } catch {
                // Skip files we can't move (e.g. permission); the app itself is the priority.
                continue
            }
        }
        return trashed
    }

    enum OwnershipResult: Equatable { case done, cancelled, blocked, failed(String) }

    /// Moves an app to the Trash through Finder, the way dragging it there would: Finder asks for
    /// the administrator password when the app belongs to the system, and is allowed to remove
    /// App Store apps that refuse every other route. Returns nil on success, or why it failed.
    /// The first time, macOS asks whether Maintain My Mac may control Finder.
    static func trashWithFinder(_ app: InstalledApp) -> String? {
        let path = app.path.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "tell application \"Finder\" to delete (POSIX file \"\(path)\" as alias)"
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return FileManager.default.fileExists(atPath: app.path.path) ? "Finder couldn't move \(app.name) to the Trash." : nil }
        let code = error[NSAppleScript.errorNumber] as? Int ?? 0
        if code == -1743 {
            return "Maintain My Mac isn't allowed to ask Finder. Turn it on in System Settings › Privacy & Security › Automation › Maintain My Mac › Finder, then try again."
        }
        if code == -128 { return "" }   // the password prompt was cancelled
        return (error[NSAppleScript.errorMessage] as? String) ?? "Finder couldn't move \(app.name) to the Trash."
    }

    /// Hands an app bundle installed for all users (owned by root) to the current user after one
    /// administrator prompt. It can then go to the Trash like any other app, and the Trash empties
    /// without asking for a password again. Synchronous: call from a background task.
    static func takeOwnership(of app: InstalledApp) -> OwnershipResult {
        let url = app.path.standardizedFileURL
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        // Only ever a real .app bundle inside an Applications folder: never a symlink, never a system path.
        guard url.pathExtension == "app", values?.isDirectory == true, values?.isSymbolicLink != true,
              url.pathComponents.count >= 3, !url.path.hasPrefix("/System/"),
              url.deletingLastPathComponent().lastPathComponent == "Applications"
                || url.path.hasPrefix("/Applications/")
        else { return .failed("\(app.name) isn't in an Applications folder, so Maintain My Mac won't change its owner.") }

        let script = "/usr/sbin/chown -R \(getuid()):\(getgid()) \(Shell.quote(url.path))"
        let out = Shell.runAsAdmin(script, prompt: "Maintain My Mac needs your password to remove \(app.name), which was installed for all users.")
        if out.ok { return .done }
        if out.cancelled { return .cancelled }
        if out.stderr.localizedCaseInsensitiveContains("Operation not permitted") { return .blocked }
        let detail = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(detail.isEmpty ? "The administrator step failed." : detail)
    }
}

/// Why an app couldn't be moved to the Trash, worded so the sheet can offer the matching fix.
enum UninstallError: LocalizedError, Equatable {
    /// Installed for all users (usually by a .pkg installer), so it belongs to root.
    case needsPassword(app: String)
    /// File permissions allow it, but macOS's App Management protection refused.
    case needsAppManagement(app: String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .needsPassword(let app):
            return "\(app) was installed for all users of this Mac, so macOS needs your administrator password to remove it."
        case .needsAppManagement(let app):
            return "macOS stopped Maintain My Mac from removing \(app). Turn on Maintain My Mac in System Settings › Privacy & Security › App Management, then try again. If it still fails, quit and reopen Maintain My Mac."
        case .failed(let message):
            return message
        }
    }

    static func classify(_ error: Error, app: InstalledApp) -> UninstallError {
        let ns = error as NSError
        let posix = (ns.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { $0.domain == NSPOSIXErrorDomain ? $0.code : nil }
        let cocoaPermission = ns.domain == NSCocoaErrorDomain
            && (ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError)
        let isPermission = cocoaPermission || posix == Int(EACCES) || posix == Int(EPERM)
        guard isPermission else { return .failed(error.localizedDescription) }
        // Moving a folder needs write access to it and to the folder it's in. If both are there and
        // macOS still says no, it's the App Management privacy protection, not file ownership.
        let fm = FileManager.default
        let writable = fm.isWritableFile(atPath: app.path.path)
            && fm.isWritableFile(atPath: app.path.deletingLastPathComponent().path)
        return writable ? .needsAppManagement(app: app.name) : .needsPassword(app: app.name)
    }
}
