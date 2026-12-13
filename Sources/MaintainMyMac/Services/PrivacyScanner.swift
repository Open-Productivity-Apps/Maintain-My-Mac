import Foundation
import SwiftUI
import AppKit

/// Finds traces of activity: browser history, caches and cookies, recent-items lists,
/// QuickLook thumbnails and shell history. Follows the Privacy page's rules (`PrivacyRules`):
/// by default only cookies unused for a month and history older than a month. Bookmarks are
/// offered but never ticked, and go to the Trash. Never touches saved passwords, open tabs or
/// extensions.
enum PrivacyScanner {

    private struct Chromium {
        let name: String, bundleID: String, support: String, caches: String
    }

    private static let chromiumBrowsers: [Chromium] = [
        .init(name: "Google Chrome", bundleID: "com.google.Chrome", support: "Google/Chrome", caches: "Google/Chrome"),
        .init(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", support: "Microsoft Edge", caches: "Microsoft Edge"),
        .init(name: "Brave", bundleID: "com.brave.Browser", support: "BraveSoftware/Brave-Browser", caches: "BraveSoftware/Brave-Browser"),
        .init(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", support: "Vivaldi", caches: "Vivaldi"),
        .init(name: "Opera", bundleID: "com.operasoftware.Opera", support: "com.operasoftware.Opera", caches: "com.operasoftware.Opera"),
        .init(name: "Arc", bundleID: "company.thebrowser.Browser", support: "Arc/User Data", caches: "Arc/User Data"),
    ]

    private static var lib: URL { FileOps.library }

    static func scan(progress: @escaping @Sendable (String) -> Void) -> [CleanGroup] {
        let fda = PermissionsManager.hasFullDiskAccess()
        let rules = PrivacyRules.current
        var groups: [CleanGroup] = []

        progress("Safari")
        if NSWorkspaceCache.appURL(for: "com.apple.Safari") != nil {
            groups.append(safari(fda: fda, rules: rules))
        }
        for b in chromiumBrowsers {
            progress(b.name)
            if let g = chromium(b, rules: rules) { groups.append(g) }
        }
        progress("Firefox")
        if let g = firefox(rules: rules) { groups.append(g) }

        progress("system traces")
        groups.append(system())
        return groups.filter { !$0.items.isEmpty || $0.unavailableReason != nil }
    }

    // MARK: Browsers

    private static func files(_ base: URL, _ names: [String]) -> [URL] {
        names.map { base.appendingPathComponent($0) }.filter(FileOps.exists)
    }

    private static func item(_ id: String, _ name: String, _ detail: String, _ urls: [URL],
                             selected: Bool, caution: String? = nil) -> CleanItem? {
        guard !urls.isEmpty else { return nil }
        let size = urls.reduce(0) { $0 + FileOps.size($1) }
        return CleanItem(id: id, name: name, detail: detail, urls: urls, size: size,
                         selected: selected, action: .delete, caution: caution)
    }

    private static func days(_ n: Int) -> String { n == 7 ? "a week" : n == 30 ? "a month" : n == 90 ? "3 months" : "\(n) days" }

    /// Old history only: the visits older than the rule's age, row by row.
    private static func oldHistory(_ id: String, browser: String, databases: [URL], rules: PrivacyRules) -> CleanItem? {
        guard !databases.isEmpty else { return nil }
        let job = BrowserData.Job(kind: .chromiumHistory, databases: databases, rules: rules, browser: browser)
        let p = BrowserData.preview(job)
        guard p.remove > 0 else { return nil }
        return CleanItem(id: id, name: "Old Browsing History",
                         detail: "\(p.remove.formatted()) visits to \(p.sites.formatted()) sites from more than \(days(rules.historyDays)) ago. Keeps \(p.keep.formatted()) recent visits.",
                         urls: databases, size: p.bytes, selected: true, action: .browserRows(job))
    }

    /// Smart cookies: those not used for the rule's age, except kept sites.
    private static func unusedCookies(_ id: String, browser: String, kind: BrowserData.Kind, databases: [URL],
                                      rules: PrivacyRules) -> CleanItem? {
        guard !databases.isEmpty else { return nil }
        let job = BrowserData.Job(kind: kind, databases: databases, rules: rules, browser: browser)
        let p = BrowserData.preview(job)
        guard p.remove > 0 else { return nil }
        return CleanItem(id: id, name: "Unused Cookies",
                         detail: "\(p.remove.formatted()) cookies from \(p.sites.formatted()) sites not used for \(days(rules.cookieDays)). Keeps \(p.keep.formatted()) you still use, so you stay signed in.",
                         urls: databases, size: p.bytes, selected: true, action: .browserRows(job))
    }

    private static func bookmarks(_ id: String, _ urls: [URL], caution: String = "Optional") -> CleanItem? {
        guard !urls.isEmpty else { return nil }
        return CleanItem(id: id, name: "Bookmarks", detail: "Your saved bookmarks. They go to the Trash, so you can put them back.",
                         urls: urls, size: urls.reduce(0) { $0 + FileOps.size($1) }, selected: false,
                         action: .trash, caution: caution)
    }

    private static func chromium(_ b: Chromium, rules: PrivacyRules) -> CleanGroup? {
        let support = lib.appendingPathComponent("Application Support/\(b.support)")
        guard FileOps.isDirectory(support) else { return nil }
        let profiles = FileOps.children(support).filter {
            let n = $0.lastPathComponent
            return n == "Default" || n.hasPrefix("Profile ") || n == "Guest Profile"
        }
        let cacheRoot = lib.appendingPathComponent("Caches/\(b.caches)")

        var history: [URL] = [], historyDBs: [URL] = [], cookies: [URL] = [], cookieDBs: [URL] = []
        var cache: [URL] = [], marks: [URL] = []
        for p in profiles {
            history += files(p, ["History", "History-journal", "Visited Links", "Top Sites",
                                 "Top Sites-journal", "Shortcuts", "Shortcuts-journal",
                                 "Network Action Predictor", "Network Action Predictor-journal"])
            historyDBs += files(p, ["History"])
            cookies += files(p, ["Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"])
            cookieDBs += files(p, ["Cookies", "Network/Cookies"])
            cache += files(p, ["Code Cache", "GPUCache", "Service Worker/CacheStorage"])
            cache += files(cacheRoot.appendingPathComponent(p.lastPathComponent), ["Cache", "Code Cache"])
            marks += files(p, ["Bookmarks", "Bookmarks.bak", "Bookmarks.msbak"])
        }
        let items = [
            rules.historyOlderOnly
                ? oldHistory("\(b.bundleID).history", browser: b.name, databases: historyDBs, rules: rules)
                : item("\(b.bundleID).history", "Browsing History", "All visited pages, top sites and address-bar suggestions", history, selected: true),
            item("\(b.bundleID).cache", "Cache", "Copies of pages and images for faster loading", cache, selected: true),
            rules.smartCookies
                ? unusedCookies("\(b.bundleID).cookies", browser: b.name, kind: .chromiumCookies, databases: cookieDBs, rules: rules)
                : item("\(b.bundleID).cookies", "All Cookies", "Website logins and preferences", cookies, selected: false, caution: "Signs you out of websites"),
            bookmarks("\(b.bundleID).bookmarks", marks),
        ].compactMap { $0 }
        return CleanGroup(id: b.bundleID, title: b.name,
                          subtitle: "History, cache, cookies and bookmarks (\(profiles.count) profile\(profiles.count == 1 ? "" : "s"))",
                          icon: "globe", tint: Theme.appsColor, items: items,
                          blockingBundleIDs: [b.bundleID], blockingAppName: b.name,
                          appPath: NSWorkspaceCache.appURL(for: b.bundleID)?.path)
    }

    private static func firefox(rules: PrivacyRules) -> CleanGroup? {
        let support = lib.appendingPathComponent("Application Support/Firefox/Profiles")
        guard FileOps.isDirectory(support) else { return nil }
        let profiles = FileOps.children(support, skipHidden: true).filter(FileOps.isDirectory)
        var cookies: [URL] = [], cookieDBs: [URL] = [], forms: [URL] = [], cache: [URL] = []
        for p in profiles {
            cookies += files(p, ["cookies.sqlite", "cookies.sqlite-wal", "cookies.sqlite-shm"])
            cookieDBs += files(p, ["cookies.sqlite"])
            forms += files(p, ["formhistory.sqlite", "formhistory.sqlite-wal"])
            cache += files(lib.appendingPathComponent("Caches/Firefox/Profiles/\(p.lastPathComponent)"), ["cache2", "startupCache"])
        }
        let items = [
            item("firefox.cache", "Cache", "Copies of pages and images for faster loading", cache, selected: true),
            item("firefox.forms", "Form History", "Text you typed into web forms", forms, selected: true),
            rules.smartCookies
                ? unusedCookies("firefox.cookies", browser: "Firefox", kind: .firefoxCookies, databases: cookieDBs, rules: rules)
                : item("firefox.cookies", "All Cookies", "Website logins and preferences", cookies, selected: false, caution: "Signs you out of websites"),
        ].compactMap { $0 }
        return CleanGroup(id: "org.mozilla.firefox", title: "Firefox",
                          subtitle: "Cache, form history and cookies. Firefox keeps history and bookmarks together, so both stay",
                          icon: "flame", tint: Theme.cachesColor, items: items,
                          blockingBundleIDs: ["org.mozilla.firefox"], blockingAppName: "Firefox",
                          appPath: NSWorkspaceCache.appURL(for: "org.mozilla.firefox")?.path)
    }

    private static func safari(fda: Bool, rules: PrivacyRules) -> CleanGroup {
        var g = CleanGroup(id: "com.apple.Safari", title: "Safari",
                           subtitle: "History, download list, cache, cookies and bookmarks",
                           icon: "safari", tint: Theme.accent, items: [],
                           blockingBundleIDs: ["com.apple.Safari"], blockingAppName: "Safari",
                           appPath: NSWorkspaceCache.appURL(for: "com.apple.Safari")?.path)
        guard fda else {
            g.unavailableReason = "Safari keeps its data in a protected folder. Grant Full Disk Access to clean it."
            return g
        }
        let safariDir = lib.appendingPathComponent("Safari")
        let container = lib.appendingPathComponent("Containers/com.apple.Safari/Data/Library")
        // Safari's history syncs through iCloud and its cookies don't record when they were last
        // used, so both are all-or-nothing here. Safari can drop old history itself.
        g.items = [
            item("safari.history", "All Browsing History",
                 rules.historyOlderOnly
                    ? "All of it, also on your other iCloud devices. To remove only old history, set Safari › Settings › General › Remove history items."
                    : "Visited pages (also removed from iCloud-synced Macs on next sync)",
                 files(safariDir, ["History.db", "History.db-wal", "History.db-shm", "History.db-lock"]),
                 selected: !rules.historyOlderOnly, caution: rules.historyOlderOnly ? "Not just old history" : nil),
            item("safari.downloads", "Download List", "The list of files Safari downloaded (not the files)",
                 files(safariDir, ["Downloads.plist"]), selected: true),
            item("safari.cache", "Cache", "Copies of pages and images for faster loading",
                 files(container, ["Caches/com.apple.Safari", "Caches/com.apple.WebKit.WebContent"]), selected: true),
            item("safari.cookies", "All Cookies",
                 "Safari doesn't record when a cookie was last used, so it's all or nothing",
                 files(container, ["Cookies/Cookies.binarycookies"]), selected: false, caution: "Signs you out of websites"),
            bookmarks("safari.bookmarks", files(safariDir, ["Bookmarks.plist"]), caution: "Optional · syncs with iCloud"),
        ].compactMap { $0 }
        return g
    }

    // MARK: System

    private static func system() -> CleanGroup {
        var items: [CleanItem] = []
        let home = FileOps.home

        // Recently used documents, apps and servers (the Apple menu ▸ Recent Items lists).
        let sfl = lib.appendingPathComponent("Application Support/com.apple.sharedfilelist")
        let recents = FileOps.children(sfl).filter {
            let n = $0.lastPathComponent
            return n.contains("RecentDocuments") || n.contains("RecentApplications")
                || n.contains("RecentServers") || n.contains("RecentHosts")
                || n.contains("ApplicationRecentDocuments")
        }
        if !recents.isEmpty {
            let paths = recents.map { Shell.quote($0.path) }.joined(separator: " ")
            items.append(CleanItem(id: "system.recents", name: "Recent Items",
                                   detail: "Recently opened documents, apps and servers",
                                   urls: recents, size: recents.reduce(0) { $0 + FileOps.size($1) },
                                   selected: true,
                                   action: .command("/bin/sh", ["-c", "rm -rf \(paths); killall sharedfilelistd 2>/dev/null; true"])))
        }

        // QuickLook thumbnails: previews of files you've looked at.
        let tmp = Shell.capture("/usr/bin/getconf", ["DARWIN_USER_CACHE_DIR"]).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ql = URL(fileURLWithPath: tmp).appendingPathComponent("com.apple.QuickLook.thumbnailcache")
        if !tmp.isEmpty, FileOps.exists(ql) {
            items.append(CleanItem(id: "system.quicklook", name: "QuickLook Thumbnails",
                                   detail: "Previews of files you've looked at, even deleted ones",
                                   urls: [ql], size: FileOps.size(ql), selected: true,
                                   action: .command("/usr/bin/qlmanage", ["-r", "cache"])))
        }

        // Shell history.
        let shellFiles = [".zsh_history", ".bash_history", ".zsh_sessions", ".python_history",
                          ".node_repl_history", ".lesshst", ".sqlite_history", ".psql_history", ".mysql_history"]
            .map { home.appendingPathComponent($0) }.filter(FileOps.exists)
        if !shellFiles.isEmpty {
            items.append(CleanItem(id: "system.shell", name: "Terminal History",
                                   detail: "Commands typed in Terminal and REPLs",
                                   urls: shellFiles, size: shellFiles.reduce(0) { $0 + FileOps.size($1) },
                                   selected: false, action: .delete, caution: "Your command history"))
        }

        items.append(CleanItem(id: "system.clipboard", name: "Clipboard",
                               detail: "Whatever is currently copied", urls: [], size: 0, selected: false,
                               action: .command("/bin/sh", ["-c", "printf '' | /usr/bin/pbcopy"])))

        return CleanGroup(id: "system", title: "System Traces",
                          subtitle: "Recent items, file previews and command history",
                          icon: "eye.slash.fill", tint: Theme.downloadsColor, items: items)
    }
}
