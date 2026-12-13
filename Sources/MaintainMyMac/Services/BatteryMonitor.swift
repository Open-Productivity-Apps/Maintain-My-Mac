import Foundation
import AppKit
import IOKit
import IOKit.ps

/// A titled list of label–value rows: what macOS reports about a battery or a disk.
struct InfoGroup: Identifiable, Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable { let label: String; let value: String; var id: String { label } }
    let title: String
    var rows: [Row]
    var id: String { title }
}

/// Battery health, live readings and the apps using the most energy. Read-only: nothing here
/// changes a setting. Samples only while something shows it (`attach` / `detach`).
@MainActor
final class BatteryMonitor: ObservableObject {
    struct Reading: Equatable {
        var percent: Int
        var isCharging: Bool
        var onPower: Bool
        var fullyCharged: Bool
        var minutesLeft: Int?          // to empty on battery, to full while charging
        var cycleCount: Int?
        var designCycles: Int?
        var designCapacity: Int?       // mAh
        var fullChargeCapacity: Int?   // mAh
        var currentCharge: Int?        // mAh
        var rawMaxCapacity: Int? = nil // mAh, the gauge's own uncorrected figure
        var instantAmperage: Double? = nil
        var atCriticalLevel = false
        var deviceName: String? = nil
        var voltage: Double?           // volts
        var amperage: Double?          // amps; negative while discharging
        var temperature: Double?       // °C, when the battery reports it
        var adapterWatts: Int?
        var adapterName: String?

        /// Power flowing out of (negative) or into (positive) the battery, in watts.
        var watts: Double? {
            guard let voltage, let amperage else { return nil }
            return voltage * amperage
        }
        /// Full-charge capacity against design capacity, when System Information doesn't say.
        var computedMaximum: Int? {
            guard let full = fullChargeCapacity, let design = designCapacity, design > 0 else { return nil }
            return Int((Double(full) / Double(design) * 100).rounded())
        }
    }

    /// What System Settings › Battery › Battery Health shows.
    struct Health: Equatable {
        enum Condition: Equatable { case normal, serviceRecommended }
        var condition: Condition?
        var maximumCapacity: Int?      // percent
        var checked: Date?
    }

    struct EnergyApp: Identifiable, Equatable {
        let pid: pid_t
        let name: String
        let bundlePath: String
        var watts: Double              // when the system accounts energy per process
        var cpu: Double                // share of one core, 0…n
        var id: pid_t { pid }
    }

    typealias DetailGroup = InfoGroup

    @Published private(set) var reading: Reading?
    @Published private(set) var health = Health()
    @Published private(set) var systemDetails: [DetailGroup] = []
    /// Recent readings for the live chart: one every 5 s while shown, last 10 minutes.
    struct Sample: Identifiable, Equatable { let date: Date; let watts: Double; let percent: Int; var id: Date { date } }
    @Published private(set) var history: [Sample] = []
    @Published private(set) var energyApps: [EnergyApp] = []
    @Published private(set) var energyMeasured = false
    @Published private(set) var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    var hasBattery: Bool { AppState.hasBattery }

    private var timer: Timer?
    private var viewers = 0
    private var sampling = false
    private var lastUsage: [pid_t: ProcessUsage] = [:]
    private var lastUsageAt: Date?

    #if DEBUG
    /// Screenshots show fixed, believable readings instead of this Mac's.
    func loadSample(_ reading: Reading, health: Health, apps: [EnergyApp], details: [DetailGroup] = [],
                    history: [Sample] = []) {
        self.reading = reading
        self.history = history
        self.health = health
        systemDetails = details
        energyApps = apps
        energyMeasured = true
    }
    #endif

    // MARK: Sampling

    /// The Battery page or the menu bar panel appeared: read now, then every 5 s while shown.
    func attach() {
        viewers += 1
        guard viewers == 1, hasBattery else { return }
        refresh()
        refreshHealthIfStale()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func detach() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        timer?.invalidate()
        timer = nil
        lastUsage = [:]
        lastUsageAt = nil
    }

    private func refresh() {
        reading = Self.readRegistry()
        if let r = reading {
            history.append(Sample(date: Date(), watts: r.watts ?? 0, percent: r.percent))
            if history.count > 120 { history.removeFirst(history.count - 120) }
        }
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        sampleEnergy()
    }

    /// System Information's health check takes a couple of seconds, so it runs off the main
    /// thread and at most every 10 minutes.
    func refreshHealthIfStale() {
        guard hasBattery, health.checked.map({ Date().timeIntervalSince($0) > 600 }) ?? true else { return }
        health.checked = Date()
        Task.detached(priority: .utility) {
            let (found, details) = Self.readSystemInfo()
            await MainActor.run { self.health = found; self.systemDetails = details }
        }
    }

    // MARK: Energy per app

    private struct ProcessUsage: Sendable { let energy: UInt64; let cpu: UInt64 }

    private func sampleEnergy() {
        guard !sampling else { return }
        sampling = true
        let apps = AppMemoryGroup.quittableApps()
        let previous = lastUsage, previousAt = lastUsageAt
        Task.detached(priority: .utility) {
            let now = Date()
            let usage = Self.readUsage()
            var ranked: [EnergyApp] = []
            var anyEnergy = false
            if let previousAt {
                let dt = now.timeIntervalSince(previousAt)
                let owners = Self.owners(of: Array(usage.keys), apps: apps)
                var byApp: [pid_t: (energy: Double, cpu: Double)] = [:]
                for (pid, u) in usage {
                    guard let owner = owners[pid], let before = previous[pid], dt > 0 else { continue }
                    let energy = Double(u.energy &- before.energy) / 1e9 / dt          // nJ → W
                    let cpu = Double(u.cpu &- before.cpu) * Self.nanosPerTick / 1e9 / dt
                    guard energy >= 0, energy < 500, cpu >= 0, cpu < 256 else { continue }
                    byApp[owner, default: (0, 0)].energy += energy
                    byApp[owner, default: (0, 0)].cpu += cpu
                    if energy > 0 { anyEnergy = true }
                }
                ranked = apps.compactMap { app in
                    guard let v = byApp[app.pid] else { return nil }
                    return EnergyApp(pid: app.pid, name: app.name, bundlePath: app.bundlePath, watts: v.energy, cpu: v.cpu)
                }
                let useEnergy = anyEnergy
                ranked = ranked
                    .filter { useEnergy ? $0.watts >= 0.1 : $0.cpu >= 0.02 }
                    .sorted { useEnergy ? $0.watts > $1.watts : $0.cpu > $1.cpu }
            }
            let result = Array(ranked.prefix(6))
            let measured = previousAt != nil
            await MainActor.run {
                self.sampling = false
                self.lastUsage = usage
                self.lastUsageAt = now
                if measured {
                    self.energyApps = result
                    self.energyMeasured = true
                }
            }
        }
    }

    /// Billed energy (nanojoules) and CPU time of every process we may read (this user's).
    nonisolated private static func readUsage() -> [pid_t: ProcessUsage] {
        let maxCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard maxCount > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(maxCount) / MemoryLayout<pid_t>.stride + 16)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [:] }
        var out: [pid_t: ProcessUsage] = [:]
        for pid in pids.prefix(Int(bytes) / MemoryLayout<pid_t>.stride) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard ok == 0 else { continue }
            out[pid] = ProcessUsage(energy: info.ri_billed_energy, cpu: info.ri_user_time + info.ri_system_time)
        }
        return out
    }

    /// The app each process belongs to: the app itself, or the app whose bundle holds its executable.
    nonisolated private static func owners(of pids: [pid_t], apps: [AppMemoryGroup.RunningApp]) -> [pid_t: pid_t] {
        var owners: [pid_t: pid_t] = [:]
        let appPIDs = Set(apps.map(\.pid))
        let prefixes = apps.map { ($0.pid, $0.bundlePath.hasSuffix("/") ? $0.bundlePath : $0.bundlePath + "/") }
        for pid in pids {
            if appPIDs.contains(pid) { owners[pid] = pid; continue }
            guard let path = ProcessSampler.executablePath(pid: pid),
                  let owner = prefixes.first(where: { path.hasPrefix($0.1) })?.0 else { continue }
            owners[pid] = owner
        }
        return owners
    }

    /// CPU times come in Mach ticks (1 ns on Intel, ~41.7 ns on Apple silicon).
    nonisolated private static let nanosPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info.denom == 0 ? 1 : Double(info.numer) / Double(info.denom)
    }()

    // MARK: Readers

    /// Live values from the battery's gas gauge. Newer macOS versions keep the capacities in
    /// `BatteryData`; older ones at the top level.
    nonisolated static func readRegistry() -> Reading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard (value("BatteryInstalled") as? Bool) ?? true else { return nil }
        let data = value("BatteryData") as? [String: Any] ?? [:]
        func int(_ key: String) -> Int? { (data[key] as? Int) ?? (value(key) as? Int) }
        func positive(_ v: Int?) -> Int? { v.flatMap { $0 > 0 && $0 < 65535 ? $0 : nil } }

        let current = int("CurrentCapacity") ?? 0
        let max = int("MaxCapacity") ?? 100
        let charging = value("IsCharging") as? Bool ?? false
        let onPower = value("ExternalConnected") as? Bool ?? false
        let minutes = charging ? positive(int("AvgTimeToFull")) : (onPower ? nil : positive(int("AvgTimeToEmpty") ?? int("TimeRemaining")))
        let temperature = (int("Temperature") ?? int("VirtualTemperature")).map { Double($0) / 100 }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]

        return Reading(
            percent: max > 0 ? min(100, current * 100 / max) : current,
            isCharging: charging,
            onPower: onPower,
            fullyCharged: value("FullyCharged") as? Bool ?? false,
            minutesLeft: minutes,
            cycleCount: int("CycleCount"),
            designCycles: positive(int("DesignCycleCount9C")),
            designCapacity: positive(int("DesignCapacity")),
            fullChargeCapacity: positive(int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity")),
            currentCharge: positive(int("AppleRawCurrentCapacity")),
            rawMaxCapacity: positive(int("AppleRawMaxCapacity")),
            instantAmperage: int("InstantAmperage").map { Double($0) / 1000 },
            atCriticalLevel: value("AtCriticalLevel") as? Bool ?? false,
            deviceName: value("DeviceName") as? String,
            voltage: (int("Voltage") ?? int("AppleRawBatteryVoltage")).map { Double($0) / 1000 },
            amperage: (int("InstantAmperage") ?? int("Amperage")).map { Double($0) / 1000 },
            temperature: temperature.flatMap { $0 > 0 && $0 < 90 ? $0 : nil },
            adapterWatts: onPower ? positive(adapter?[kIOPSPowerAdapterWattsKey] as? Int) : nil,
            adapterName: onPower ? (adapter?["Name"] as? String ?? adapter?["Description"] as? String) : nil)
    }

    /// The condition and maximum capacity exactly as System Settings shows them, plus every other
    /// battery, charger and power setting System Information reports. Falls back to the power
    /// source's own health flag.
    nonisolated static func readSystemInfo() -> (Health, [DetailGroup]) {
        var health = Health(checked: Date())
        let out = Shell.capture("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"], timeout: 20)
        let sections = ((try? JSONSerialization.jsonObject(with: Data(out.stdout.utf8))) as? [String: Any])?["SPPowerDataType"] as? [[String: Any]] ?? []
        let details = detailGroups(sections)
        if let info = sections.lazy.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first {
            if let raw = info["sppower_battery_health"] as? String {
                health.condition = ["good", "normal"].contains(raw.lowercased()) ? .normal : .serviceRecommended
            }
            if let max = info["sppower_battery_health_maximum_capacity"] as? String {
                health.maximumCapacity = Int(max.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
            }
        }
        if health.condition == nil,
           let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                      (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                      let flag = d[kIOPSBatteryHealthKey] as? String else { continue }
                health.condition = flag == kIOPSGoodValue ? .normal : .serviceRecommended
            }
        }
        return (health, details)
    }

    /// System Information's sections as labelled rows, in the order it lists them.
    nonisolated private static func detailGroups(_ sections: [[String: Any]]) -> [DetailGroup] {
        var groups: [DetailGroup] = []
        func add(_ title: String, _ dict: [String: Any]?) {
            guard let dict else { return }
            let rows = dict.keys.sorted().compactMap { key -> DetailGroup.Row? in
                guard !key.hasPrefix("_"), let value = text(dict[key]) else { return nil }
                return DetailGroup.Row(label: label(key), value: value)
            }
            if !rows.isEmpty { groups.append(DetailGroup(title: title, rows: rows)) }
        }
        for s in sections {
            add("Battery", s["sppower_battery_model_info"] as? [String: Any])
            add("Charge", s["sppower_battery_charge_info"] as? [String: Any])
            add("Health", s["sppower_battery_health_info"] as? [String: Any])
            add("Power settings on battery", s["Battery Power"] as? [String: Any])
            add("Power settings on adapter", s["AC Power"] as? [String: Any])
            if (s["_name"] as? String) == "sppower_ac_charger_information" {
                add("Charger", s.filter { $0.key != "_name" && $0.key != "_items" })
            }
        }
        return groups
    }

    nonisolated private static let labels: [String: String] = [
        "sppower_battery_device_name": "Device name", "sppower_battery_firmware_version": "Firmware",
        "sppower_battery_hardware_revision": "Hardware revision", "sppower_battery_cell_revision": "Cell revision",
        "sppower_battery_manufacturer": "Manufacturer", "sppower_battery_serial_number": "Serial number",
        "sppower_battery_pack_lot_code": "Pack lot code", "sppower_battery_pcb_lot_code": "Board lot code",
        "sppower_battery_at_warn_level": "Low-battery warning", "sppower_battery_fully_charged": "Fully charged",
        "sppower_battery_is_charging": "Charging", "sppower_battery_state_of_charge": "State of charge",
        "sppower_battery_cycle_count": "Cycle count", "sppower_battery_health": "Condition",
        "sppower_battery_health_maximum_capacity": "Maximum capacity",
        "sppower_battery_charger_connected": "Connected", "sppower_ac_charger_watts": "Wattage",
        "sppower_ac_charger_name": "Name", "sppower_ac_charger_manufacturer": "Manufacturer",
        "sppower_ac_charger_family": "Family", "sppower_ac_charger_serial_number": "Serial number",
        "sppower_ac_charger_ID": "ID", "sppower_ac_charger_hardware_version": "Hardware version",
        "sppower_ac_charger_firmware_version": "Firmware",
        "Display Sleep Timer": "Display sleep (min)", "System Sleep Timer": "System sleep (min)",
        "Disk Sleep Timer": "Disk sleep (min)", "Hibernate Mode": "Hibernate mode", "Wake On LAN": "Wake for network access",
        "LowPowerMode": "Low Power Mode", "PrioritizeNetworkReachabilityOverSleep": "Prioritise network over sleep",
        "Sleep On Power Button": "Sleep on power button", "ReduceBrightness": "Slightly dim on battery",
        "Current Power Source": "Current power source", "High Power Mode": "High Power Mode",
    ]

    nonisolated private static func label(_ key: String) -> String {
        if let l = labels[key] { return l }
        let words = key.replacingOccurrences(of: "sppower_", with: "").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    nonisolated private static func text(_ value: Any?) -> String? {
        switch value {
        case let s as String:
            switch s.uppercased() { case "TRUE", "YES": return "Yes"; case "FALSE", "NO": return "No"; default: return s }
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }
}
