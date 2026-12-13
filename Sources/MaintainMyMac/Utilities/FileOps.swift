import Foundation

/// File-system helpers shared by every cleaning module.
/// All of these touch the disk synchronously: call them off the main thread.
enum FileOps {

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var library: URL { home.appendingPathComponent("Library") }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    static func isDirectory(_ url: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
    }

    static func size(_ url: URL) -> Int64 { StorageScanner.directorySize(at: url) }

    /// Immediate children of a folder (hidden files included unless `skipHidden`).
    static func children(_ dir: URL, skipHidden: Bool = false) -> [URL] {
        let opts: FileManager.DirectoryEnumerationOptions = skipHidden ? [.skipsHiddenFiles] : []
        return (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: opts)) ?? []
    }

    static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func lastOpened(_ url: URL) -> Date? {
        let v = try? url.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey])
        return v?.contentAccessDate ?? v?.contentModificationDate
    }

    /// Permanently removes `url`. If the whole item can't be removed (some files are
    /// locked or protected), removes what it can. Returns the bytes actually freed.
    @discardableResult
    static func delete(_ url: URL, knownSize: Int64? = nil) -> Int64 {
        let fm = FileManager.default
        guard exists(url) || (try? url.checkResourceIsReachable()) == true || isSymlink(url) else { return 0 }
        let before = knownSize ?? size(url)
        if (try? fm.removeItem(at: url)) != nil { return before }
        if isDirectory(url) {
            for child in children(url) { delete(child) }
        }
        return max(0, before - size(url))
    }

    /// Moves `url` to the Trash. Returns the bytes moved (0 if it failed).
    @discardableResult
    static func trash(_ url: URL, knownSize: Int64? = nil) -> Int64 {
        let before = knownSize ?? size(url)
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return before
        } catch {
            return 0
        }
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    /// Paths that must never be deleted, shredded or trashed by any module.
    static func isProtected(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        let h = home.path
        let exact: Set<String> = ["/", h, "/Users", "/Applications", "/Library", "/System", "/Volumes",
                                  "\(h)/Library", "\(h)/Desktop", "\(h)/Documents", "\(h)/Downloads",
                                  "\(h)/Movies", "\(h)/Music", "\(h)/Pictures", "\(h)/Public",
                                  "\(h)/Applications"]
        if exact.contains(p) { return true }
        for prefix in ["/System/", "/usr/", "/bin/", "/sbin/", "/private/", "/Library/", "/opt/", "/cores/"]
        where p.hasPrefix(prefix) { return true }
        return false
    }

    /// Opens Finder with the item selected.
    static func reveal(_ url: URL) {
        Shell.run("/usr/bin/open", ["-R", url.path])
    }
}

/// Compares dotted version strings ("1.10.2" > "1.9"). Non-numeric parts are ignored.
enum VersionCompare {
    static func components(_ v: String) -> [Int] {
        v.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }
    /// True when `a` is strictly newer than `b`.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = components(a), y = components(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
