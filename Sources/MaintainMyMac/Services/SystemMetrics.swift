import Foundation
import Darwin

/// Reads system-wide memory stats straight from the Mach kernel,
/// matching the way Activity Monitor splits memory into App / Wired / Compressed / Cached.
enum SystemMetrics {

    static let pageSize: UInt64 = {
        var size: vm_size_t = 0
        host_page_size(mach_host_self(), &size)
        return UInt64(size)
    }()

    static let totalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory

    static func currentMemory() -> MemorySnapshot {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()

        let kr = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }

        let total = totalMemory
        guard kr == KERN_SUCCESS else {
            return MemorySnapshot(timestamp: Date(), total: total, used: 0, appMemory: 0,
                                  wired: 0, compressed: 0, cached: 0, free: total, pressure: .normal)
        }

        let ps = pageSize
        let appMemory = UInt64(stats.internal_page_count) * ps        // anonymous (app) memory
        let wired = UInt64(stats.wire_count) * ps
        let compressed = UInt64(stats.compressor_page_count) * ps
        let cached = UInt64(stats.external_page_count) * ps           // file-backed, reclaimable
        let free = (UInt64(stats.free_count) + UInt64(stats.speculative_count)) * ps
        let used = appMemory &+ wired &+ compressed

        let pressure = derivePressure(total: total, free: free, cached: cached, compressed: compressed)

        return MemorySnapshot(timestamp: Date(), total: total, used: used, appMemory: appMemory,
                              wired: wired, compressed: compressed, cached: cached, free: free,
                              pressure: pressure, swap: swapUsed())
    }

    private static func derivePressure(total: UInt64, free: UInt64, cached: UInt64, compressed: UInt64) -> MemoryPressure {
        guard total > 0 else { return .normal }
        let available = Double(free + cached) / Double(total)
        let compressionRatio = Double(compressed) / Double(total)
        if available < 0.05 || compressionRatio > 0.30 { return .critical }
        if available < 0.18 || compressionRatio > 0.18 { return .warning }
        return .normal
    }

    /// Swap usage from sysctl vm.swapusage.
    /// Swap in detail: total and used, how many swap files back it, and the pages moved out to
    /// disk and back in since the Mac started.
    struct SwapDetail { let used: UInt64; let total: UInt64; let files: Int; let pagesOut: UInt64; let pagesIn: UInt64 }

    static func swapDetail() -> SwapDetail {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        _ = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Volumes/VM"))?
            .filter { $0.hasPrefix("swapfile") }.count ?? 0
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        } == KERN_SUCCESS
        return SwapDetail(used: usage.xsu_used, total: usage.xsu_total, files: files,
                          pagesOut: ok ? stats.swapouts : 0, pagesIn: ok ? stats.swapins : 0)
    }

    static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        let r = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        return r == 0 ? usage.xsu_used : 0
    }
}
