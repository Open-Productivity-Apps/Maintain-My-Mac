import Foundation
import SwiftUI
import AppKit

// MARK: - Model shared by the Cleanup and Privacy modules

/// How an item is removed.
enum CleanAction: Equatable {
    case delete                       // permanent (caches, logs: apps rebuild them)
    case trash                        // recoverable (anything a person might want back)
    case command(String, [String])    // run a tool (e.g. reset the QuickLook cache)
    case browserRows(BrowserData.Job) // remove old rows from a browser database (smart cookies, old history)
}

struct CleanItem: Identifiable, Equatable {
    let id: String
    let name: String
    var detail: String?
    var urls: [URL]
    var size: Int64
    var selected: Bool
    var action: CleanAction = .delete
    /// Shown as a small warning chip next to the name.
    var caution: String? = nil

    var revealURL: URL? { urls.first }
}

struct CleanGroup: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    var items: [CleanItem]
    /// Apps that must be closed before this group can be cleaned (bundle ids).
    var blockingBundleIDs: [String] = []
    var blockingAppName: String? = nil
    /// Shown instead of the list when the group couldn't be read (e.g. needs Full Disk Access).
    var unavailableReason: String? = nil
    /// When set, the group shows this app's real icon instead of `icon`.
    var appPath: String? = nil
    /// Replaces "Needs access" under the title when the group can't be cleaned from here.
    var unavailableCaption: String? = nil
    /// Where to send the person when the group can't be cleaned from here (default: Full Disk Access).
    var unavailableAction: SettingsLink? = nil

    struct SettingsLink: Equatable { let title: String; let url: URL }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedSize: Int64 { items.filter(\.selected).reduce(0) { $0 + $1.size } }
    var selectedCount: Int { items.filter(\.selected).count }
    var allSelected: Bool { !items.isEmpty && items.allSatisfy(\.selected) }
    var noneSelected: Bool { items.allSatisfy { !$0.selected } }

    var isBlocked: Bool {
        blockingBundleIDs.contains { id in !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    }
}

struct CleanResult {
    var freed: Int64 = 0
    var done = 0
    var failed = 0
    var skippedGroups: [String] = []
}

enum CleanEngine {
    /// Removes the selected items of every unblocked group. Runs off the main thread.
    static func run(_ groups: [CleanGroup], progress: @escaping @Sendable (String) -> Void) -> CleanResult {
        var result = CleanResult()
        for group in groups {
            let items = group.items.filter(\.selected)
            guard !items.isEmpty else { continue }
            if group.isBlocked {
                result.skippedGroups.append(group.blockingAppName ?? group.title)
                continue
            }
            progress(group.title)
            for item in items {
                switch item.action {
                case .delete:
                    var freed: Int64 = 0
                    for url in item.urls where !FileOps.isProtected(url) {
                        freed += FileOps.delete(url, knownSize: item.urls.count == 1 ? item.size : nil)
                    }
                    result.freed += freed
                    if freed > 0 || item.size == 0 { result.done += 1 } else { result.failed += 1 }
                case .trash:
                    var moved: Int64 = 0
                    var ok = true
                    for url in item.urls where !FileOps.isProtected(url) {
                        let m = FileOps.trash(url, knownSize: item.urls.count == 1 ? item.size : nil)
                        if m == 0 && FileOps.exists(url) { ok = false }
                        moved += m
                    }
                    result.freed += moved
                    if ok { result.done += 1 } else { result.failed += 1 }
                case .command(let path, let args):
                    if Shell.capture(path, args, timeout: 120).ok { result.done += 1 } else { result.failed += 1 }
                    result.freed += item.size
                case .browserRows(let job):
                    if let freed = BrowserData.clean(job) { result.freed += freed; result.done += 1 } else { result.failed += 1 }
                }
            }
        }
        return result
    }
}

// MARK: - Store

/// One scan-then-clean module (Cleanup, Privacy). The scanner is a plain function so the
/// same store type serves both modules; views receive the store explicitly.
@MainActor
final class CleanModuleStore: ObservableObject {
    typealias Producer = @Sendable (_ progress: @escaping @Sendable (String) -> Void) -> [CleanGroup]

    @Published var groups: [CleanGroup] = []
    @Published var isScanning = false
    @Published var isCleaning = false
    @Published var status = ""
    @Published var lastScan: Date?
    @Published var focusedGroupID: String?
    @Published var lastResult: CleanResult?

    private let producer: Producer

    /// Scan again after cleaning (for modules whose items are commands, like permission resets).
    let rescanAfterClean: Bool

    init(rescanAfterClean: Bool = false, producer: @escaping Producer) {
        self.rescanAfterClean = rescanAfterClean
        self.producer = producer
    }

    var allSelected: Bool { itemCount > 0 && groups.allSatisfy { $0.items.isEmpty || $0.allSelected } }

    var totalSize: Int64 { groups.reduce(0) { $0 + $1.totalSize } }
    var selectedSize: Int64 { groups.reduce(0) { $0 + $1.selectedSize } }
    var selectedCount: Int { groups.reduce(0) { $0 + $1.selectedCount } }
    var itemCount: Int { groups.reduce(0) { $0 + $1.items.count } }
    var scanned: Bool { lastScan != nil }

    var focusedGroup: CleanGroup? {
        groups.first { $0.id == focusedGroupID } ?? groups.first
    }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        status = "Starting…"
        let producer = self.producer
        let found = await Task.detached(priority: .userInitiated) {
            producer { s in Task { @MainActor in self.status = s } }
        }.value
        groups = found
        if focusedGroupID == nil || !found.contains(where: { $0.id == focusedGroupID }) {
            focusedGroupID = found.first(where: { !$0.items.isEmpty })?.id ?? found.first?.id
        }
        lastScan = Date()
        isScanning = false
        status = ""
    }

    @discardableResult
    func clean() async -> CleanResult {
        guard !isCleaning else { return CleanResult() }
        isCleaning = true
        let snapshot = groups
        let (result, remaining) = await Task.detached(priority: .userInitiated) {
            let r = CleanEngine.run(snapshot) { s in Task { @MainActor in self.status = "Cleaning \(s)…" } }
            // Drop what's gone; re-measure anything only partly removed (locked files).
            let after: [CleanGroup] = snapshot.map { g in
                var g = g
                g.items = g.items.compactMap { item in
                    guard item.selected else { return item }
                    if case .command = item.action { return nil }
                    if case .browserRows = item.action { return nil }   // the files stay; the old rows are gone
                    let left = item.urls.filter(FileOps.exists)
                    if left.isEmpty { return nil }
                    var copy = item
                    copy.size = left.reduce(0) { $0 + FileOps.size($1) }
                    return copy.size > 0 ? copy : nil
                }
                return g
            }
            return (r, after)
        }.value
        groups = remaining
        lastResult = result
        isCleaning = false
        status = ""
        if rescanAfterClean { await scan() }
        return result
    }

    // MARK: Selection

    func toggle(item: CleanItem, in group: CleanGroup) {
        guard let gi = groups.firstIndex(where: { $0.id == group.id }),
              let ii = groups[gi].items.firstIndex(where: { $0.id == item.id }) else { return }
        groups[gi].items[ii].selected.toggle()
    }

    func setAll(_ selected: Bool) {
        for g in groups.indices { for i in groups[g].items.indices { groups[g].items[i].selected = selected } }
    }

    func setGroup(_ group: CleanGroup, selected: Bool) {
        guard let gi = groups.firstIndex(where: { $0.id == group.id }) else { return }
        for i in groups[gi].items.indices { groups[gi].items[i].selected = selected }
    }
}
