import Foundation

/// Computes the boot volume's capacity and a macOS-style category breakdown.
/// Categories that can be measured cheaply are scanned directly; everything else
/// (the OS, frameworks, hidden system data) rolls up into "System & Other".
enum StorageScanner {

    static func volumeInfo() -> VolumeInfo {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeNameKey
        ]
        var info = VolumeInfo()
        if let values = try? url.resourceValues(forKeys: keys) {
            info.total = Int64(values.volumeTotalCapacity ?? 0)
            // "important usage" reflects what the user can realistically reclaim.
            let important = values.volumeAvailableCapacityForImportantUsage ?? 0
            info.available = important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0)
            info.name = values.volumeName ?? "Macintosh HD"
        }
        return info
    }

    /// Builds the category breakdown. Pass a progress callback for the scanning UI.
    /// Each category folder is measured concurrently so the whole scan is bounded
    /// by the slowest single category rather than their sum.
    static func categories(progress: ((String) -> Void)? = nil) -> (VolumeInfo, [StorageCategory]) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let volume = volumeInfo()
        progress?("disk")

        // Each "group" sums one or more folders into a category bucket.
        let groups: [[String]] = [
            ["/Applications", home.appendingPathComponent("Applications").path],                 // apps
            [home.appendingPathComponent("Documents").path],                                     // documents
            [home.appendingPathComponent("Pictures").path, home.appendingPathComponent("Movies").path, home.appendingPathComponent("Music").path], // media
            [home.appendingPathComponent("Downloads").path],                                     // downloads
            [home.appendingPathComponent("Library/Caches").path],                                // caches
            [home.appendingPathComponent("Library/Developer").path],                             // developer
            [home.appendingPathComponent(".Trash").path]                                         // trash
        ]
        var totals = [Int64](repeating: 0, count: groups.count)
        totals.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: groups.count) { i in
                buf[i] = groups[i].reduce(0) { $0 + directorySize(at: URL(fileURLWithPath: $1)) }
            }
        }
        let apps = totals[0], documents = totals[1], media = totals[2]
        let downloads = totals[3], caches = totals[4], developer = totals[5], trash = totals[6]

        let measured = apps + documents + downloads + media + caches + developer + trash
        let systemAndOther = max(0, volume.used - measured)

        var cats: [StorageCategory] = [
            StorageCategory(id: "apps", name: "Applications", bytes: apps, colorHint: .apps, systemImage: "app.badge"),
            StorageCategory(id: "documents", name: "Documents", bytes: documents, colorHint: .documents, systemImage: "doc"),
            StorageCategory(id: "media", name: "Photos & Media", bytes: media, colorHint: .media, systemImage: "photo"),
            StorageCategory(id: "downloads", name: "Downloads", bytes: downloads, colorHint: .downloads, systemImage: "arrow.down.circle"),
            StorageCategory(id: "caches", name: "Caches", bytes: caches, colorHint: .caches, systemImage: "internaldrive"),
            StorageCategory(id: "developer", name: "Developer", bytes: developer, colorHint: .developer, systemImage: "hammer"),
            StorageCategory(id: "trash", name: "Trash", bytes: trash, colorHint: .trash, systemImage: "trash"),
            StorageCategory(id: "system", name: "System & Other", bytes: systemAndOther, colorHint: .system, systemImage: "gearshape"),
        ]
        cats.removeAll { $0.bytes <= 0 && $0.id != "system" }
        cats.sort { $0.bytes > $1.bytes }
        return (volume, cats)
    }

    /// Recursively sums the allocated size of every file under `url`.
    /// Space a file or folder takes on its own disk. Symlinks count as nothing (like /tmp, which
    /// points into /private: the target is counted where it lives), and other disks mounted inside
    /// a folder (disk images, simulator runtimes, system cryptexes) are left out, so nothing is
    /// counted twice. App bundles and other packages are counted in full.
    static func directorySize(at url: URL, isCancelled: () -> Bool = { false }) -> Int64 {
        let fm = FileManager.default
        if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return 0 }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return fileAllocatedSize(url)
        }
        let rootVolume = (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .volumeIdentifierKey]
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                             errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if isCancelled() { break }
            let v = try? fileURL.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true {
                if let rootVolume, let volume = v?.volumeIdentifier as? NSObject, !volume.isEqual(rootVolume) {
                    enumerator.skipDescendants()
                }
                continue
            }
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        return total
    }

    private static func fileAllocatedSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
    }
}
