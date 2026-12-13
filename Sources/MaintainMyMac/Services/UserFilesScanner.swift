import Foundation

/// Finds user-reclaimable files: big files, stale downloads, app caches,
/// the Trash, and developer junk (Xcode DerivedData, archives, simulators).
enum UserFilesScanner {

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Regular files at least `minBytes` large under the common user folders.
    static func largeFiles(minBytes: Int64 = 100 * 1024 * 1024,
                           limit: Int = 200,
                           isCancelled: () -> Bool = { false }) -> [UserFile] {
        let roots = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]
            .map { home.appendingPathComponent($0) }
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey, .contentModificationDateKey]
        var found: [UserFile] = []

        for root in roots where fm.fileExists(atPath: root.path) {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                        errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                if isCancelled() { break }
                guard let v = try? url.resourceValues(forKeys: Set(keys)),
                      v.isRegularFile == true else { continue }
                let size = Int64(v.totalFileAllocatedSize ?? 0)
                guard size >= minBytes else { continue }
                found.append(UserFile(url: url, name: url.lastPathComponent, sizeBytes: size,
                                      modified: v.contentModificationDate, isDirectory: false,
                                      category: .largeFiles))
            }
        }
        return Array(found.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(limit))
    }

    /// Top-level items in a folder with their sizes (used for Downloads / Trash).
    static func topLevelItems(in dir: URL, category: FileCategory,
                              isCancelled: () -> Bool = { false }) -> [UserFile] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: dir,
                                                         includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                                                         options: []) else { return [] }
        var items: [UserFile] = []
        for url in contents {
            if isCancelled() { break }
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let size = StorageScanner.directorySize(at: url, isCancelled: isCancelled)
            let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            items.append(UserFile(url: url, name: url.lastPathComponent, sizeBytes: size,
                                  modified: mod, isDirectory: isDir.boolValue, category: category))
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    static func downloads(isCancelled: () -> Bool = { false }) -> [UserFile] {
        topLevelItems(in: home.appendingPathComponent("Downloads"), category: .downloads, isCancelled: isCancelled)
    }

    static func trash(isCancelled: () -> Bool = { false }) -> [UserFile] {
        topLevelItems(in: home.appendingPathComponent(".Trash"), category: .trash, isCancelled: isCancelled)
    }

    /// Subfolders of ~/Library/Caches with their sizes — these are generally safe to clear.
    static func caches(isCancelled: () -> Bool = { false }) -> [UserFile] {
        topLevelItems(in: home.appendingPathComponent("Library/Caches"), category: .caches, isCancelled: isCancelled)
    }

    static func developerJunk(isCancelled: () -> Bool = { false }) -> [UserFile] {
        let fm = FileManager.default
        let dev = home.appendingPathComponent("Library/Developer")
        let candidates: [(String, String)] = [
            ("Xcode/DerivedData", "Derived Data"),
            ("Xcode/Archives", "Archives"),
            ("Xcode/iOS DeviceSupport", "iOS Device Support"),
            ("Xcode/watchOS DeviceSupport", "watchOS Device Support"),
            ("CoreSimulator/Caches", "Simulator Caches"),
            ("CoreSimulator/Devices", "Simulator Devices")
        ]
        var items: [UserFile] = []
        for (sub, label) in candidates {
            if isCancelled() { break }
            let url = dev.appendingPathComponent(sub)
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = StorageScanner.directorySize(at: url, isCancelled: isCancelled)
            guard size > 0 else { continue }
            items.append(UserFile(url: url, name: label, sizeBytes: size, modified: nil,
                                  isDirectory: true, category: .developerJunk))
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// Move the given files to the Trash; returns total bytes successfully trashed.
    @discardableResult
    static func moveToTrash(_ files: [UserFile]) -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for f in files {
            do {
                try fm.trashItem(at: f.url, resultingItemURL: nil)
                freed += f.sizeBytes
            } catch { continue }
        }
        return freed
    }

    /// Permanently empties the Trash.
    static func emptyTrash() {
        let items = trash()
        let fm = FileManager.default
        for item in items { try? fm.removeItem(at: item.url) }
    }
}
