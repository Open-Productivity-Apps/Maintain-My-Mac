import Foundation
import AppKit

/// Quitting / relaunching apps and purging inactive memory.
enum ProcessControl {

    enum ControlError: LocalizedError {
        case notRunning, terminateFailed, noBundle
        var errorDescription: String? {
            switch self {
            case .notRunning: return "That app is no longer running."
            case .terminateFailed: return "The app refused to quit."
            case .noBundle: return "Couldn't locate the app to relaunch."
            }
        }
    }

    static func runningApp(pid: pid_t) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid)
    }

    /// Politely asks an app to quit (sends the standard Quit Apple event).
    @discardableResult
    static func quit(pid: pid_t, force: Bool = false) -> Bool {
        guard let app = runningApp(pid: pid) else { return false }
        return force ? app.forceTerminate() : app.terminate()
    }

    /// Quit, then relaunch from the same bundle once it has exited.
    static func relaunch(_ process: ProcessMemory) async throws {
        guard let app = runningApp(pid: process.pid) else { throw ControlError.notRunning }
        guard let url = app.bundleURL else { throw ControlError.noBundle }
        guard app.terminate() else { throw ControlError.terminateFailed }

        // Wait (bounded) for the process to actually exit before relaunching.
        for _ in 0..<40 where !app.isTerminated {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// What one free-up run changed, read from the system before and after.
    struct FreeResult {
        var quit = 0
        var appMemory: Int64 = 0      // drop in app memory
        var compressed: Int64 = 0     // drop in compressed memory
        var swap: Int64 = 0           // drop in swap
        var used: Int64 = 0           // drop in total memory used
    }

    /// Frees memory the only way macOS allows: by quitting (or relaunching) the apps that hold it.
    /// An app's compressed pages and swap belong to it and are released the moment it exits;
    /// nothing can clear them while it keeps running. No password, no `purge`.
    static func freeMemory(quitting apps: [AppMemoryGroup], relaunch: Bool) async -> FreeResult {
        let before = SystemMetrics.currentMemory()
        var result = FreeResult()
        for app in apps {
            let proc = ProcessMemory(pid: app.pid, name: app.name, bundleID: app.bundleID, footprint: app.footprint, isApp: true)
            if relaunch {
                if (try? await ProcessControl.relaunch(proc)) != nil { result.quit += 1 }
            } else if ProcessControl.quit(pid: app.pid) {
                result.quit += 1
            }
        }
        // Apps take a moment to close (and may ask to save documents); the kernel then reclaims
        // their pages. Wait until memory use stops falling, for up to about eight seconds.
        var last = SystemMetrics.currentMemory()
        var steady = 0
        for _ in 0..<16 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            let now = SystemMetrics.currentMemory()
            steady = Int64(last.used) - Int64(now.used) < 16 * 1_048_576 ? steady + 1 : 0
            last = now
            if steady >= 3 { break }
        }
        result.appMemory = max(0, Int64(before.appMemory) - Int64(last.appMemory))
        result.compressed = max(0, Int64(before.compressed) - Int64(last.compressed))
        result.swap = max(0, Int64(before.swap) - Int64(last.swap))
        result.used = max(0, Int64(before.used) - Int64(last.used))
        return result
    }
}

/// A running app together with its helper processes (Chrome renderers, Electron helpers, XPC
/// services inside its bundle), so the memory shown is what quitting it really gives back.
struct AppMemoryGroup: Identifiable, Equatable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let bundleID: String?
    let bundlePath: String
    var footprint: UInt64          // app + compressed memory of every process in the group
    var helpers: Int
    var isLeakSuspect: Bool
    let isActive: Bool

    struct RunningApp: Sendable { let pid: pid_t; let name: String; let bundleID: String?; let bundlePath: String; let isActive: Bool }

    /// Running apps that can be quit (regular apps, not Finder or this app), read on the main thread.
    @MainActor static func quittableApps() -> [RunningApp] {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != me,
                  app.bundleIdentifier != "com.apple.finder", let url = app.bundleURL else { return nil }
            return RunningApp(pid: app.processIdentifier, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                              bundleID: app.bundleIdentifier, bundlePath: url.path, isActive: app.isActive)
        }
    }

    /// Groups sampled processes under the app whose bundle their executable lives in. Off the main thread.
    static func groups(apps: [RunningApp], processes: [ProcessMemory]) -> [AppMemoryGroup] {
        var groups: [pid_t: AppMemoryGroup] = [:]
        for app in apps {
            groups[app.pid] = AppMemoryGroup(pid: app.pid, name: app.name, bundleID: app.bundleID, bundlePath: app.bundlePath,
                                             footprint: 0, helpers: 0, isLeakSuspect: false, isActive: app.isActive)
        }
        let prefixes = apps.map { ($0.pid, $0.bundlePath.hasSuffix("/") ? $0.bundlePath : $0.bundlePath + "/") }
        for proc in processes {
            if groups[proc.pid] != nil {
                groups[proc.pid]!.footprint += proc.footprint
                if proc.isLeakSuspect { groups[proc.pid]!.isLeakSuspect = true }
                continue
            }
            guard let path = ProcessSampler.executablePath(pid: proc.pid),
                  let owner = prefixes.first(where: { path.hasPrefix($0.1) })?.0 else { continue }
            groups[owner]!.footprint += proc.footprint
            groups[owner]!.helpers += 1
            if proc.isLeakSuspect { groups[owner]!.isLeakSuspect = true }
        }
        return groups.values.filter { $0.footprint > 0 }.sorted { $0.footprint > $1.footprint }
    }
}
