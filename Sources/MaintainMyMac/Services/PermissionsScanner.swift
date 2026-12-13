import Foundation
import AppKit
import SQLite3

/// Audits the privacy permissions apps were given (Full Disk Access, Accessibility, Screen
/// Recording…) and finds the ones worth clearing:
///  - switched off in System Settings, so the entry does nothing but clutter the list;
///  - belonging to apps not opened for six months or more;
///  - left behind by apps that were deleted.
///
/// Permissions live in macOS's privacy (TCC) database, which only an app with Full Disk Access
/// can read. Clearing goes through Apple's `tccutil`, which resets an app's entry the same way
/// the − button in System Settings does. `tccutil` can only reach apps that are still installed,
/// and the database itself is protected by System Integrity Protection, so entries of deleted
/// apps have to be removed in System Settings.
enum PermissionsScanner {

    struct Entry { let service: String; let client: String; let allowed: Bool; let modified: Date? }

    static let unusedAfter: TimeInterval = 180 * 86_400

    static func scan(progress: @escaping @Sendable (String) -> Void) -> [CleanGroup] {
        progress("privacy database")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let databases = ["/Library/Application Support/com.apple.TCC/TCC.db",
                         home + "/Library/Application Support/com.apple.TCC/TCC.db"]   // per-user one: older macOS
        let readable = databases.compactMap(read)
        guard !readable.isEmpty else {
            var g = CleanGroup(id: "permissions", title: "App Permissions", subtitle: "Privacy permissions given to apps",
                               icon: "lock.shield.fill", tint: Theme.accent2, items: [])
            g.unavailableReason = "Reading which apps have which permissions needs Full Disk Access."
            return [g]
        }
        let me = Bundle.main.bundleIdentifier ?? "app.maintainmymac"
        let entries = readable.flatMap { $0 }.filter { $0.client != me }   // never this app's own entries

        progress("installed apps")
        struct AppInfo { let url: URL?; let name: String; let lastUsed: Date? }
        var apps: [String: AppInfo] = [:]
        for client in Set(entries.map(\.client)) {
            let url = NSWorkspaceCache.appURL(for: client)
            let name = url.map { $0.deletingPathExtension().lastPathComponent } ?? client
            apps[client] = AppInfo(url: url, name: name, lastUsed: url.flatMap(AppManager.lastUsedDate))
        }

        var off: [CleanItem] = []
        var unused: [CleanItem] = []
        var gone: [String: [String]] = [:]      // deleted app id → services
        let now = Date()

        for entry in entries.sorted(by: { (apps[$0.client]?.name ?? "") < (apps[$1.client]?.name ?? "") }) {
            guard let app = apps[entry.client] else { continue }
            guard let url = app.url else { gone[entry.client, default: []].append(serviceName(entry.service)); continue }
            if !entry.allowed {
                off.append(CleanItem(id: "off:\(entry.service):\(entry.client)",
                                     name: "\(app.name) — \(serviceName(entry.service))",
                                     detail: "Switched off" + (entry.modified.map { " · changed " + Format.relativeDate($0) } ?? ""),
                                     urls: [url], size: 0, selected: true,
                                     action: .command("/usr/bin/tccutil", ["reset", shortService(entry.service), entry.client])))
            }
        }

        // Apps not opened for months that still hold permissions: one item per app.
        let allowedByApp = Dictionary(grouping: entries.filter(\.allowed), by: \.client)
        for (client, granted) in allowedByApp.sorted(by: { (apps[$0.key]?.name ?? "") < (apps[$1.key]?.name ?? "") }) {
            guard let app = apps[client], let url = app.url, let last = app.lastUsed,
                  now.timeIntervalSince(last) > unusedAfter else { continue }
            let services = granted.map { serviceName($0.service) }.sorted().joined(separator: ", ")
            unused.append(CleanItem(id: "unused:\(client)", name: app.name,
                                    detail: "\(services) · last opened \(Format.relativeDate(last))",
                                    urls: [url], size: 0, selected: false,
                                    action: .command("/usr/bin/tccutil", ["reset", "All", client]),
                                    caution: "Removes all its permissions"))
        }

        var groups = [
            CleanGroup(id: "off", title: "Switched Off", subtitle: "Permissions turned off in System Settings that still clutter its lists",
                       icon: "togglepower", tint: Theme.systemColor, items: off),
            CleanGroup(id: "unused", title: "Unused Apps", subtitle: "Apps not opened for 6+ months that can still reach your data",
                       icon: "clock.badge.exclamationmark", tint: Theme.cachesColor, items: unused),
        ]
        if !gone.isEmpty {
            var g = CleanGroup(id: "gone", title: "Deleted Apps", subtitle: "Still listed in System Settings after the app was removed",
                               icon: "questionmark.app.dashed", tint: Theme.pressureRed, items: [])
            let list = gone.keys.sorted().prefix(12).map { "\($0) (\(Set(gone[$0]!).sorted().joined(separator: ", ")))" }
            g.unavailableReason = "macOS only lets you remove these in System Settings: select the app there and click −.\n\n"
                + list.joined(separator: "\n") + (gone.count > 12 ? "\n…and \(gone.count - 12) more" : "")
            g.unavailableCaption = "\(gone.count) app\(gone.count == 1 ? "" : "s") · remove in Settings"
            g.unavailableAction = CleanGroup.SettingsLink(title: "Open Privacy & Security",
                                                          url: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
            groups.append(g)
        }
        return groups
    }

    /// Rows of the `access` table, or nil when the database can't be opened (no Full Disk Access).
    private static func read(_ path: String) -> [Entry]? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT service, client, auth_value, last_modified FROM access WHERE client_type = 0"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        var out: [Entry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let s = sqlite3_column_text(stmt, 0), let c = sqlite3_column_text(stmt, 1) else { continue }
            let modified = sqlite3_column_int64(stmt, 3)
            out.append(Entry(service: String(cString: s), client: String(cString: c),
                             allowed: sqlite3_column_int(stmt, 2) == 2,
                             modified: modified > 0 ? Date(timeIntervalSince1970: TimeInterval(modified)) : nil))
        }
        return out
    }

    static func shortService(_ service: String) -> String {
        service.hasPrefix("kTCCService") ? String(service.dropFirst("kTCCService".count)) : service
    }

    static func serviceName(_ service: String) -> String {
        switch shortService(service) {
        case "SystemPolicyAllFiles": return "Full Disk Access"
        case "Accessibility": return "Accessibility"
        case "PostEvent": return "Control the computer"
        case "ScreenCapture": return "Screen Recording"
        case "ListenEvent": return "Input Monitoring"
        case "DeveloperTool": return "Developer Tools"
        case "EndpointSecurityClient": return "Endpoint Security"
        case "SystemPolicyAppBundles": return "App Management"
        case "SystemPolicyAppData": return "App Data"
        case "SystemPolicySysAdminFiles": return "Administer the Mac"
        case "SystemPolicyDesktopFolder": return "Desktop Folder"
        case "SystemPolicyDocumentsFolder": return "Documents Folder"
        case "SystemPolicyDownloadsFolder": return "Downloads Folder"
        case "SystemPolicyNetworkVolumes": return "Network Volumes"
        case "SystemPolicyRemovableVolumes": return "Removable Volumes"
        case "FileProviderDomain", "FileProviderPresence": return "File Providers"
        case "Camera": return "Camera"
        case "Microphone": return "Microphone"
        case "AppleEvents": return "Automation"
        case "Photos", "PhotosAdd": return "Photos"
        case "AddressBook": return "Contacts"
        case "Calendar": return "Calendars"
        case "Reminders": return "Reminders"
        case "MediaLibrary": return "Media & Apple Music"
        case "BluetoothAlways": return "Bluetooth"
        case "Location", "LocationServices": return "Location"
        case "SpeechRecognition": return "Speech Recognition"
        default: return shortService(service)
        }
    }
}
