import Foundation
import SwiftUI

// MARK: - Storage

struct VolumeInfo: Equatable {
    var name: String = "Macintosh HD"
    var total: Int64 = 0
    var available: Int64 = 0
    var used: Int64 { max(0, total - available) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct StorageCategory: Identifiable, Equatable {
    let id: String
    let name: String
    var bytes: Int64
    let colorHint: CategoryColor
    let systemImage: String

    var color: Color { colorHint.color }
}

enum CategoryColor: Equatable {
    case apps, documents, system, caches, downloads, trash, developer, media, other, free
    var color: Color {
        switch self {
        case .apps: return Theme.appsColor
        case .documents: return Theme.documentsColor
        case .system: return Theme.systemColor
        case .caches: return Theme.cachesColor
        case .downloads: return Theme.downloadsColor
        case .trash: return Theme.trashColor
        case .developer: return Theme.developerColor
        case .media: return Theme.mediaColor
        case .other: return Theme.otherColor
        case .free: return Theme.freeColor
        }
    }
}

// MARK: - Apps

struct InstalledApp: Identifiable, Equatable {
    var id: String { path.path }
    let name: String
    let bundleID: String?
    let path: URL
    var sizeBytes: Int64
    let lastUsed: Date?
    let isSystem: Bool
    var iconPath: String?   // resolved lazily to keep model Sendable-friendly

    static func == (lhs: InstalledApp, rhs: InstalledApp) -> Bool { lhs.id == rhs.id }
}

// MARK: - User files

enum FileCategory: String, CaseIterable, Identifiable {
    case largeFiles = "Large Files"
    case downloads = "Downloads"
    case caches = "Caches"
    case trash = "Trash"
    case developerJunk = "Developer Junk"
    var id: String { rawValue }
    var systemImage: String {
        switch self {
        case .largeFiles: return "doc.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .caches: return "internaldrive.fill"
        case .trash: return "trash.fill"
        case .developerJunk: return "hammer.fill"
        }
    }
}

struct UserFile: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let name: String
    let sizeBytes: Int64
    let modified: Date?
    let isDirectory: Bool
    var category: FileCategory
}

// MARK: - Memory

enum MemoryPressure: Int, Comparable {
    case normal = 0, warning = 1, critical = 2
    static func < (l: MemoryPressure, r: MemoryPressure) -> Bool { l.rawValue < r.rawValue }
    var label: String {
        switch self { case .normal: return "Normal"; case .warning: return "Elevated"; case .critical: return "Critical" }
    }
    var color: Color {
        switch self { case .normal: return Theme.pressureGreen; case .warning: return Theme.pressureYellow; case .critical: return Theme.pressureRed }
    }
}

struct MemorySnapshot: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let total: UInt64
    let used: UInt64        // app + wired + compressed (what's actually consuming RAM)
    let appMemory: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64      // file-backed, reclaimable
    let free: UInt64
    let pressure: MemoryPressure
    var swap: UInt64 = 0    // swap in use (lives "above" physical RAM)
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct ProcessMemory: Identifiable, Equatable {
    var id: Int32 { pid }
    let pid: Int32
    let name: String
    var bundleID: String?
    var footprint: UInt64
    var isApp: Bool          // has a GUI / appears in NSWorkspace
    var trendBytesPerSec: Double = 0   // recent-window slope, >0 means growing
    var sampleCount: Int = 0

    /// A leak suspect must have been observed for a while (not just startup churn),
    /// be steadily climbing, and already hold a meaningful amount of memory.
    var isLeakSuspect: Bool {
        sampleCount >= 30                       // ≈ 1 minute of monitoring at 2s
            && trendBytesPerSec > 800_000       // ≈ 48 MB/min sustained growth
            && footprint > 200 * 1024 * 1024    // already using > 200 MB
    }
}

// MARK: - Login items

enum LoginItemKind: String {
    case loginItem = "Login Item"
    case launchAgent = "Launch Agent"
    case launchDaemon = "Launch Daemon"
}

struct LoginItem: Identifiable, Equatable {
    var id: String { (sourcePath ?? label) + label }
    let label: String
    let program: String?
    let sourcePath: String?      // plist or app path that backs this entry
    let kind: LoginItemKind
    var enabled: Bool
    let scope: String            // "User" or "System"
    var isApple: Bool
    /// The app this item belongs to, so the list can say "Disk Drill" and not only
    /// "com.cleverfiles.cfbackd".
    var ownerName: String? = nil
    var ownerPath: String? = nil
}

// MARK: - Unified notifications (one toast for the whole app)

struct Toast: Identifiable, Equatable {
    enum Kind { case success, info, warning, error }
    let id = UUID()
    var message: String
    var kind: Kind = .info
}

// MARK: - Scan aggregation

struct ScanSummary: Equatable {
    var reclaimableBytes: Int64 = 0
    var cachesBytes: Int64 = 0
    var trashBytes: Int64 = 0
    var downloadsBytes: Int64 = 0
    var developerJunkBytes: Int64 = 0
    var largeFileCount: Int = 0
    var loginItemCount: Int = 0
    var leakSuspectCount: Int = 0
    var lastScan: Date?
}
