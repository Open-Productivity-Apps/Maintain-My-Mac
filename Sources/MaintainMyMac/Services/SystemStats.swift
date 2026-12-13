import Foundation
import Darwin
import IOKit
import IOKit.ps

/// Live CPU, network and battery readings for the menu bar panel.
@MainActor
final class SystemStatsMonitor: ObservableObject {
    struct Battery: Equatable {
        var percent: Int; var charging: Bool; var onAC: Bool; var minutesLeft: Int?
        /// Power into (positive) or out of (negative) the battery, from its gauge.
        var watts: Double? = nil
    }

    @Published private(set) var cpu: Double = 0              // 0…1, all cores
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var downBytesPerSec: Double = 0
    @Published private(set) var upBytesPerSec: Double = 0
    @Published private(set) var battery: Battery?
    @Published private(set) var uptime: TimeInterval = 0

    private var timer: Timer?
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?

    func start(interval: TimeInterval = 2) {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        if let t = Self.cpuTicks() {
            if let last = lastTicks, t.total > last.total {
                cpu = Double(t.busy - last.busy) / Double(t.total - last.total)
                cpuHistory.append(cpu)
                if cpuHistory.count > 60 { cpuHistory.removeFirst(cpuHistory.count - 60) }
            }
            lastTicks = t
        }
        let now = Date()
        let net = Self.networkBytes()
        if let last = lastNet {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0 {
                downBytesPerSec = Double(net.rx &- last.rx) / dt
                upBytesPerSec = Double(net.tx &- last.tx) / dt
                if downBytesPerSec < 0 || downBytesPerSec > 1e11 { downBytesPerSec = 0 }
                if upBytesPerSec < 0 || upBytesPerSec > 1e11 { upBytesPerSec = 0 }
            }
        }
        lastNet = (net.rx, net.tx, now)
        battery = Self.readBattery()
        uptime = ProcessInfo.processInfo.systemUptime
    }

    // MARK: Readers

    private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        var cpus: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpus, &info, &count) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(cpus) {
            let base = Int(CPU_STATE_MAX) * i
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let sys = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        return (busy, total)
    }

    private static func networkBytes() -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let a = p.pointee
            let name = String(cString: a.ifa_name)
            if let addr = a.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               !name.hasPrefix("lo"), let data = a.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                rx += UInt64(d.ifi_ibytes); tx += UInt64(d.ifi_obytes)
            }
            ptr = a.ifa_next
        }
        return (rx, tx)
    }

    /// Voltage × current from the battery's gauge (two registry reads).
    private static func gaugeWatts() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func int(_ key: String) -> Int? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
        }
        guard let mv = int("Voltage"), let ma = int("InstantAmperage") ?? int("Amperage") else { return nil }
        return Double(mv) * Double(ma) / 1_000_000
    }

    private static func readBattery() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let mins = d[kIOPSTimeToEmptyKey] as? Int
            return Battery(percent: max > 0 ? cur * 100 / max : cur, charging: charging, onAC: onAC,
                           minutesLeft: (mins ?? -1) > 0 ? mins : nil, watts: gaugeWatts())
        }
        return nil
    }
}
