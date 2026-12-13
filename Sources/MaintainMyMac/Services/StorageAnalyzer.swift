import Foundation
import AppKit
import Combine

/// One entry (file or folder) in the drill-down, with its recursive size.
struct DirNode: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let name: String
    var size: Int64
    let isDirectory: Bool
    var childCount: Int
    var measuring: Bool = false
    /// Where a symlink points ("/private/tmp"); it takes no space itself.
    var linkTarget: String? = nil
    /// A folder macOS doesn't let this app read (root-only system folders).
    var noAccess = false
    /// An app bundle or other package: shown as one item, not opened like a folder.
    var isPackage: Bool { isDirectory && ["app", "bundle", "framework", "plugin", "kext"].contains(url.pathExtension.lowercased()) }
    var canOpen: Bool { isDirectory && !isPackage && linkTarget == nil && !noAccess }
}

/// A named starting point for the analyzer.
struct AnalyzerRoot: Identifiable, Equatable {
    var id: String { url.path }
    let title: String
    let systemImage: String
    let url: URL
}

/// Backs the Storage Analyzer tab: a Finder-like, breadcrumb drill-down that
/// measures each folder's recursive size **in parallel** (showing rows immediately
/// and filling sizes in as they compute) and lets you remove anything.
@MainActor
final class AnalyzerStore: ObservableObject {
    @Published var stack: [DirNode] = []          // breadcrumb; last = current folder
    @Published var children: [DirNode] = []
    @Published var selection: Set<String> = []
    @Published var isLoading = false
    @Published var progressFraction: Double = 0
    @Published var progressText = ""

    var current: DirNode? { stack.last }
    var currentTotal: Int64 { children.reduce(0) { $0 + $1.size } }
    var largest: Int64 { children.map(\.size).max() ?? 1 }
    var selectedNodes: [DirNode] { children.filter { selection.contains($0.id) } }
    /// The top of the disk, the home folder and ~/Library: selecting all of any of them would
    /// mean trashing what the Mac or the account runs on, so Select All isn't offered there.
    var isEssentialFolder: Bool {
        guard let path = current?.url.standardizedFileURL.path else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        return ["/", home, home + "/Library"].contains(path)
    }
    var selectedSize: Int64 { selectedNodes.reduce(0) { $0 + $1.size } }

    private var generation = 0
    private var measuredCount = 0
    private var sizeCache: [String: (size: Int64, count: Int)] = [:]   // path -> measured result (per session)

    static let roots: [AnalyzerRoot] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            AnalyzerRoot(title: "Whole Mac", systemImage: "internaldrive", url: URL(fileURLWithPath: "/")),
            AnalyzerRoot(title: "Home", systemImage: "house", url: home),
            AnalyzerRoot(title: "Caches", systemImage: "shippingbox", url: home.appendingPathComponent("Library/Caches")),
            AnalyzerRoot(title: "Applications", systemImage: "app.badge", url: URL(fileURLWithPath: "/Applications")),
            AnalyzerRoot(title: "Downloads", systemImage: "arrow.down.circle", url: home.appendingPathComponent("Downloads")),
            AnalyzerRoot(title: "Developer", systemImage: "hammer", url: home.appendingPathComponent("Library/Developer"))
        ]
    }()

    /// Friendly name for a path (so the breadcrumb shows "Home", not the username).
    static func friendlyName(_ url: URL) -> String {
        if url.path == "/" { return StorageScanner.volumeInfo().name }
        if url == FileManager.default.homeDirectoryForCurrentUser { return "Home" }
        if let match = roots.first(where: { $0.url == url }) { return match.title }
        return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }

    func setRoot(_ url: URL, title: String? = nil) {
        let node = DirNode(url: url, name: title ?? Self.friendlyName(url), size: 0, isDirectory: true, childCount: 0)
        stack = [node]
        loadChildren()
    }

    func open(_ node: DirNode) {
        guard node.canOpen else { NSWorkspace.shared.activateFileViewerSelecting([node.url]); return }
        stack.append(DirNode(url: node.url, name: Self.friendlyName(node.url), size: node.size, isDirectory: true, childCount: node.childCount))
        loadChildren()
    }

    func goTo(index: Int) {
        guard index < stack.count else { return }
        stack = Array(stack.prefix(index + 1))
        loadChildren()
    }

    func goUp() {
        guard stack.count > 1 else { return }
        stack.removeLast()
        loadChildren()
    }

    // MARK: Loading (parallel + incremental)

    func loadChildren() {
        guard let dir = current?.url else { return }
        generation += 1
        let gen = generation
        selection.removeAll()
        isLoading = true
        progressFraction = 0
        progressText = "Measuring \(current?.name ?? "folder")…"
        let cache = sizeCache   // snapshot for the background task

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let entries = (try? fm.contentsOfDirectory(at: dir,
                                                       includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                       options: [])) ?? []
            // Show every row immediately. Anything we've already measured this session
            // is filled instantly from cache; only the rest needs measuring.
            let initial: [DirNode] = entries.map { url -> DirNode in
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                    let target = (try? fm.destinationOfSymbolicLink(atPath: url.path)) ?? ""
                    return DirNode(url: url, name: url.lastPathComponent, size: 0, isDirectory: false,
                                   childCount: 0, measuring: false, linkTarget: target)
                }
                var isDir: ObjCBool = false
                fm.fileExists(atPath: url.path, isDirectory: &isDir)
                if let hit = cache[url.path] {
                    return DirNode(url: url, name: url.lastPathComponent, size: hit.size,
                                   isDirectory: isDir.boolValue, childCount: max(0, hit.count), measuring: false,
                                   noAccess: hit.count < 0)
                }
                return DirNode(url: url, name: url.lastPathComponent, size: 0,
                               isDirectory: isDir.boolValue, childCount: 0, measuring: true)
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

            await self.publishInitial(initial, gen: gen)
            let pending = initial.enumerated().filter { $0.element.measuring }.map { $0.offset }
            if pending.isEmpty { await self.finish(gen: gen); return }

            // Measure the uncached children concurrently; fill each size in as it finishes.
            let maxInflight = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
            await withTaskGroup(of: (Int, Int64, Int).self) { group in
                var cursor = 0
                let total = pending.count
                func schedule(_ k: Int) {
                    let i = pending[k]
                    let node = initial[i]
                    group.addTask {
                        let size = StorageScanner.directorySize(at: node.url) { false }
                        var count = 0
                        if node.isDirectory {
                            // -1: macOS won't let this app look inside (root-only system folders).
                            count = ((try? FileManager.default.contentsOfDirectory(atPath: node.url.path))?.count) ?? -1
                        }
                        return (i, size, count)
                    }
                }
                while cursor < min(maxInflight, total) { schedule(cursor); cursor += 1 }
                for await (i, size, count) in group {
                    if await self.stale(gen) { group.cancelAll(); return }
                    await self.updateNode(id: initial[i].id, size: size, count: count, total: total, gen: gen)
                    if cursor < total { schedule(cursor); cursor += 1 }
                }
            }
            await self.finish(gen: gen)
        }
    }

    /// Clears cached sizes for the current folder's children and rescans from disk.
    func rescan() {
        for child in children { sizeCache[child.url.path] = nil }
        loadChildren()
    }

    private func stale(_ gen: Int) -> Bool { gen != generation }

    private func publishInitial(_ nodes: [DirNode], gen: Int) {
        guard gen == generation else { return }
        children = nodes
        measuredCount = 0
    }

    /// Fills in one measured size and keeps the list biggest-first as sizes arrive (rows still
    /// being measured stay at the bottom). Found by id, so deleting rows mid-scan can't misplace it.
    private func updateNode(id: String, size: Int64, count: Int, total: Int, gen: Int) {
        guard gen == generation, let index = children.firstIndex(where: { $0.id == id }) else { return }
        children[index].size = size
        children[index].childCount = max(0, count)
        children[index].noAccess = count < 0
        children[index].measuring = false
        sizeCache[children[index].url.path] = (size, count)
        measuredCount += 1
        progressFraction = total > 0 ? Double(measuredCount) / Double(total) : 1
        children.sort { a, b in
            if a.measuring != b.measuring { return !a.measuring }
            return a.size != b.size ? a.size > b.size : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func finish(gen: Int) {
        guard gen == generation else { return }
        children.sort { $0.size > $1.size }
        isLoading = false
        progressFraction = 1
        progressText = ""
    }

    func deleteSelected() {
        let fm = FileManager.default
        let ids = selection
        for node in selectedNodes { try? fm.trashItem(at: node.url, resultingItemURL: nil) }
        children.removeAll { ids.contains($0.id) }
        selection.removeAll()
    }
}
