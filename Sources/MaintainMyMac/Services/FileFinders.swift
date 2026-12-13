import Foundation
import CryptoKit
import AppKit
import Security
import SwiftUI

// MARK: - Leftovers (support files of apps that are no longer installed)

enum LeftoversScanner {

    private static let locations = [
        // Caches are left to System Junk, which already lists every one of them.
        "Application Support", "Preferences", "Containers", "Saved Application State",
        "Logs", "HTTPStorages", "WebKit", "Cookies", "Application Scripts", "LaunchAgents"
    ]

    /// Reverse-DNS names (com.vendor.app) whose vendor has no installed app at all.
    /// Matching on the vendor prefix keeps helpers and shared frameworks of installed
    /// apps safe, at the cost of missing a few orphans — the right trade-off here.
    static func scan(installedBundleIDs: Set<String>) -> [CleanItem] {
        let lib = FileOps.library
        let vendors = Set(installedBundleIDs.map(vendor))
        let ownVendor = vendor(Bundle.main.bundleIdentifier ?? "app.maintainmymac")
        var urls: [URL] = []
        var ids: [String: String] = [:]

        for loc in locations {
            for url in FileOps.children(lib.appendingPathComponent(loc), skipHidden: true) {
                var name = url.lastPathComponent
                for ext in [".plist", ".savedState", ".binarycookies"] where name.hasSuffix(ext) {
                    name = String(name.dropLast(ext.count))
                }
                guard let id = bundleLikeID(name) else { continue }
                let v = vendor(id)
                if v == ownVendor || vendors.contains(v) { continue }
                if NSWorkspaceCache.appURL(for: id) != nil { continue }
                urls.append(url); ids[url.path] = id
            }
        }

        return JunkScanner.measure(urls) { url, size in
            guard size > 0 else { return nil }
            let kind = url.deletingLastPathComponent().lastPathComponent
            return CleanItem(id: url.path, name: ids[url.path] ?? url.lastPathComponent,
                             detail: "~/Library/\(kind)", urls: [url], size: size,
                             selected: true, action: .trash)
        }.sorted { $0.size > $1.size }
    }

    /// Returns the name if it looks like a third-party bundle id ("com.vendor.app").
    private static func bundleLikeID(_ name: String) -> String? {
        let parts = name.split(separator: ".")
        guard parts.count >= 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }),
              let tld = parts.first, tld.count <= 6, tld.allSatisfy(\.isLetter)
        else { return nil }
        let lower = name.lowercased()
        if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.") || lower.hasPrefix("systemgroup.") { return nil }
        return name
    }

    private static func vendor(_ id: String) -> String {
        id.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
    }

    /// Bundle ids of every app Launch Services knows about, plus running processes.
    static func installedBundleIDs(apps: [InstalledApp]) -> Set<String> {
        var ids = Set(apps.compactMap(\.bundleID))
        for app in NSWorkspace.shared.runningApplications { if let id = app.bundleIdentifier { ids.insert(id) } }
        let extra = ["/System/Library/CoreServices", "/Applications/Utilities", "/System/Applications/Utilities",
                     "/Library/Application Support", "/Library/PreferencePanes"]
        for dir in extra {
            for url in FileOps.children(URL(fileURLWithPath: dir), skipHidden: true) {
                if let id = Bundle(url: url)?.bundleIdentifier { ids.insert(id) }
                // Vendor folders in /Library/Application Support hold helper bundles.
                for sub in FileOps.children(url, skipHidden: true) where ["app", "bundle", "plugin"].contains(sub.pathExtension) {
                    if let id = Bundle(url: sub)?.bundleIdentifier { ids.insert(id) }
                }
            }
        }
        return ids
    }
}

// MARK: - Duplicates

struct DuplicateGroup: Identifiable, Equatable {
    let id: String          // content hash
    var files: [UserFile]
    var keep: String        // path of the copy to keep
    var wasted: Int64 { files.dropFirst().reduce(0) { $0 + $1.sizeBytes } }
}

enum DuplicateFinder {
    static let defaultRoots = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"]

    /// Size → partial hash → full hash, so only real candidates are read in full.
    static func scan(roots: [URL], minBytes: Int64 = 1_000_000,
                     progress: @escaping @Sendable (String) -> Void) -> [DuplicateGroup] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        var bySize: [Int64: [UserFile]] = [:]
        var creation: [String: Date] = [:]
        var count = 0

        for root in roots where FileOps.exists(root) {
            progress("Listing \(root.lastPathComponent)…")
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                        errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                      let size = v.fileSize, Int64(size) >= minBytes else { continue }
                let f = UserFile(url: url, name: url.lastPathComponent, sizeBytes: Int64(size),
                                 modified: v.contentModificationDate, isDirectory: false, category: .largeFiles)
                bySize[Int64(size), default: []].append(f)
                creation[url.path] = v.creationDate
                count += 1
                if count % 500 == 0 { progress("Listed \(count) files…") }
            }
        }

        let sameSize = bySize.values.filter { $0.count > 1 }
        var groups: [DuplicateGroup] = []
        var checked = 0
        for candidates in sameSize {
            checked += candidates.count
            progress("Comparing \(checked) files…")
            // Partial hash on the first 64 KB weeds out most look-alikes cheaply.
            let partial = Dictionary(grouping: candidates) { hash($0.url, limit: 65_536) ?? UUID().uuidString }
            for (_, group) in partial where group.count > 1 {
                let full = Dictionary(grouping: group) { hash($0.url, limit: nil) ?? UUID().uuidString }
                for (digest, files) in full where files.count > 1 {
                    // Keep a copy outside Downloads when there is one (a download is usually the
                    // second copy of something filed elsewhere), and the oldest of those.
                    let downloads = FileOps.home.appendingPathComponent("Downloads").path + "/"
                    let sorted = files.sorted {
                        let d0 = $0.url.path.hasPrefix(downloads), d1 = $1.url.path.hasPrefix(downloads)
                        if d0 != d1 { return !d0 }
                        return (creation[$0.url.path] ?? .distantFuture) < (creation[$1.url.path] ?? .distantFuture)
                    }
                    groups.append(DuplicateGroup(id: digest, files: sorted, keep: sorted[0].id))
                }
            }
        }
        return groups.sorted { $0.wasted > $1.wasted }
    }

    private static func hash(_ url: URL, limit: Int?) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            let chunk = min(1 << 20, remaining)
            guard let data = try? h.read(upToCount: chunk), !data.isEmpty else { break }
            hasher.update(data: data)
            remaining -= data.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Shredder

enum Shredder {
    /// Overwrites each file once with random bytes, then deletes it. On SSDs (every
    /// modern Mac) wear-levelling means overwriting can't guarantee the old blocks are
    /// gone — the UI says so — but it does make the file unrecoverable by ordinary tools.
    static func shred(_ urls: [URL], progress: @escaping @Sendable (String) -> Void) -> (removed: Int, freed: Int64, failed: [String]) {
        var removed = 0, freed: Int64 = 0
        var failed: [String] = []
        for url in urls {
            if FileOps.isProtected(url) { failed.append(url.lastPathComponent); continue }
            progress(url.lastPathComponent)
            let size = FileOps.size(url)
            overwrite(url)
            if (try? FileManager.default.removeItem(at: url)) != nil {
                removed += 1; freed += size
            } else {
                failed.append(url.lastPathComponent)
            }
        }
        return (removed, freed, failed)
    }

    private static func overwrite(_ url: URL) {
        if FileOps.isDirectory(url) {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
            for case let f as URL in e where (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                overwriteFile(f)
            }
        } else {
            overwriteFile(url)
        }
    }

    private static func overwriteFile(_ url: URL) {
        guard let h = try? FileHandle(forUpdating: url) else { return }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), end > 0 else { return }
        try? h.seek(toOffset: 0)
        var written: UInt64 = 0
        let block = 1 << 20
        var buffer = [UInt8](repeating: 0, count: block)
        while written < end {
            let n = Int(min(UInt64(block), end - written))
            _ = SecRandomCopyBytes(kSecRandomDefault, n, &buffer)
            try? h.write(contentsOf: Data(buffer[0..<n]))
            written += UInt64(n)
        }
        try? h.synchronize()
        try? h.truncate(atOffset: 0)
    }
}
