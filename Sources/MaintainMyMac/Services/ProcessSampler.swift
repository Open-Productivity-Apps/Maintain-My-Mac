import Foundation
import Darwin
import AppKit

/// Samples per-process physical memory footprint (the same metric Activity Monitor
/// shows under "Memory"). Works for processes owned by the current user without root.
enum ProcessSampler {

    /// The name and bundle id of a running GUI app.
    struct AppIdentity: Sendable { let name: String; let bundleID: String? }

    /// Running GUI apps by pid. Main thread only: there AppKit keeps `NSRunningApplication`'s
    /// properties cached, while on any other thread each property read is a synchronous round-trip
    /// to Launch Services. Reading them from the sampler cost most of a CPU core.
    @MainActor static func runningApps() -> [pid_t: AppIdentity] {
        var apps: [pid_t: AppIdentity] = [:]
        for app in NSWorkspace.shared.runningApplications {
            apps[app.processIdentifier] = AppIdentity(name: app.localizedName ?? "", bundleID: app.bundleIdentifier)
        }
        return apps
    }

    /// Memory footprint for every process we can read, tagging GUI apps. Any thread.
    static func sample(apps: [pid_t: AppIdentity]) -> [ProcessMemory] {
        var results: [ProcessMemory] = []
        for pid in allPIDs() {
            guard pid > 0 else { continue }
            guard let footprint = physFootprint(pid: pid), footprint > 0 else { continue }

            if let app = apps[pid] {
                let name = app.name.isEmpty ? (processName(pid: pid) ?? "PID \(pid)") : app.name
                results.append(ProcessMemory(pid: pid, name: name, bundleID: app.bundleID,
                                             footprint: footprint, isApp: true))
            } else {
                guard let name = processName(pid: pid) else { continue }
                results.append(ProcessMemory(pid: pid, name: name, bundleID: nil,
                                             footprint: footprint, isApp: false))
            }
        }
        return results.sorted { $0.footprint > $1.footprint }
    }

    private static func allPIDs() -> [pid_t] {
        let maxCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard maxCount > 0 else { return [] }
        let capacity = Int(maxCount) / MemoryLayout<pid_t>.stride + 16
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [] }
        let count = Int(bytes) / MemoryLayout<pid_t>.stride
        return Array(pids.prefix(count)).filter { $0 != 0 }
    }

    static func physFootprint(pid: pid_t) -> UInt64? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    /// Full path of a process's executable (nil for processes we can't inspect).
    static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Short process name (at most 2 × MAXCOMLEN bytes), read into a stack buffer: this runs for
    /// every process on every sample.
    static func processName(pid: pid_t) -> String? {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 128) { buffer in
            let len = proc_name(pid, buffer.baseAddress, UInt32(buffer.count))
            guard len > 0 else { return nil }
            return String(decoding: UnsafeRawBufferPointer(start: buffer.baseAddress, count: Int(len)), as: UTF8.self)
        }
    }
}
