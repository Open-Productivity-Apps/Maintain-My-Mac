import Foundation

/// The startup disk's health and space, the drive behind it, every mounted volume, and everything
/// `diskutil` and System Information report. Read-only; loaded when the Disk page opens.
@MainActor
final class DiskMonitor: ObservableObject {
    struct Summary: Equatable, Sendable {
        var volumeName = "Macintosh HD"
        var fileSystem = "APFS"
        var capacity: Int64 = 0          // the container (or volume) the startup disk lives in
        var free: Int64 = 0              // available right now
        var availableForImportant: Int64 = 0   // free plus space macOS can purge on demand
        var smart: String?               // "Verified", "Failing", "Not Supported"
        var model: String?
        var firmware: String?
        var driveSize: Int64?
        var solidState: Bool?
        var trim: Bool?
        var connection: String?          // "Apple Fabric", "PCI-Express", "SATA", "USB"
        var isInternal = true
        var fileVault: Bool?
        var sealed: Bool?

        var used: Int64 { max(0, capacity - free) }
        var usedFraction: Double { capacity > 0 ? Double(used) / Double(capacity) : 0 }
        var purgeable: Int64 { max(0, availableForImportant - free) }
        var smartFailing: Bool { smart?.lowercased().contains("fail") == true }
    }

    struct Volume: Identifiable, Equatable, Sendable {
        let path: String
        let name: String
        let format: String
        let capacity: Int64
        let free: Int64
        let isInternal: Bool
        let isRemovable: Bool
        var id: String { path }
        var usedFraction: Double { capacity > 0 ? Double(capacity - free) / Double(capacity) : 0 }
    }

    @Published private(set) var summary: Summary?
    @Published private(set) var volumes: [Volume] = []
    @Published private(set) var details: [InfoGroup] = []
    @Published private(set) var loading = false
    private var loadedAt: Date?

    #if DEBUG
    func loadSample(_ summary: Summary, volumes: [Volume], details: [InfoGroup]) {
        self.summary = summary
        self.volumes = volumes
        self.details = details
        loadedAt = Date()
    }
    #endif

    /// Reads everything again unless it was read in the last 30 seconds.
    func load(force: Bool = false) {
        guard !loading, force || loadedAt.map({ Date().timeIntervalSince($0) > 30 }) ?? true else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let found = Self.read()
            await MainActor.run {
                self.summary = found.0
                self.volumes = found.1
                self.details = found.2
                self.loadedAt = Date()
                self.loading = false
            }
        }
    }

    // MARK: Readers

    nonisolated private static func plist(_ args: [String]) -> [String: Any] {
        let out = Shell.capture("/usr/sbin/diskutil", args, timeout: 20)
        guard let data = out.stdout.data(using: .utf8),
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [:] }
        return obj
    }

    nonisolated private static func read() -> (Summary, [Volume], [InfoGroup]) {
        var s = Summary()
        let root = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedFormatDescriptionKey,
                                         .volumeIsInternalKey, .volumeIsRemovableKey]
        if let v = try? root.resourceValues(forKeys: keys) {
            s.volumeName = v.volumeName ?? s.volumeName
            s.capacity = Int64(v.volumeTotalCapacity ?? 0)
            s.free = Int64(v.volumeAvailableCapacity ?? 0)
            s.availableForImportant = v.volumeAvailableCapacityForImportantUsage ?? s.free
        }

        // The startup volume, then the whole drive it sits on.
        let vol = plist(["info", "-plist", "/"])
        if let fs = vol["FilesystemName"] as? String { s.fileSystem = fs }
        if let size = vol["APFSContainerSize"] as? Int64, size > 0 { s.capacity = size }
        if let free = vol["APFSContainerFree"] as? Int64, free > 0, s.free == 0 { s.free = free }
        s.fileVault = vol["FileVault"] as? Bool
        s.sealed = (vol["Sealed"] as? String).map { $0.lowercased() == "yes" }
        s.isInternal = vol["Internal"] as? Bool ?? true
        s.connection = vol["BusProtocol"] as? String

        let store = (vol["APFSPhysicalStores"] as? [[String: Any]])?.first?["APFSPhysicalStore"] as? String
            ?? vol["ParentWholeDisk"] as? String ?? "disk0"
        let whole = store.replacingOccurrences(of: #"s\d+$"#, with: "", options: .regularExpression)
        let disk = plist(["info", "-plist", whole])
        s.smart = disk["SMARTStatus"] as? String ?? vol["SMARTStatus"] as? String
        s.solidState = disk["SolidState"] as? Bool ?? vol["SolidState"] as? Bool
        s.driveSize = disk["TotalSize"] as? Int64 ?? disk["Size"] as? Int64
        if let name = disk["MediaName"] as? String, !name.isEmpty { s.model = name }
        if let bus = disk["BusProtocol"] as? String { s.connection = bus }

        // System Information's drive entry (NVMe or SATA): model, firmware, TRIM, link.
        let sp = Shell.capture("/usr/sbin/system_profiler", ["SPNVMeDataType", "SPSerialATADataType", "-json"], timeout: 20)
        var driveInfo: [String: Any] = [:]
        if let json = try? JSONSerialization.jsonObject(with: Data(sp.stdout.utf8)) as? [String: Any] {
            for key in ["SPNVMeDataType", "SPSerialATADataType"] {
                for controller in json[key] as? [[String: Any]] ?? [] {
                    for item in controller["_items"] as? [[String: Any]] ?? [] where (item["bsd_name"] as? String) == whole {
                        driveInfo = item
                        driveInfo["_controller"] = controller["_name"]
                    }
                }
            }
        }
        if let model = driveInfo["device_model"] as? String ?? driveInfo["_name"] as? String { s.model = model.trimmingCharacters(in: .whitespaces) }
        s.firmware = driveInfo["device_revision"] as? String
        if let trim = (driveInfo["spnvme_trim_support"] ?? driveInfo["spsata_trim_support"]) as? String { s.trim = trim.lowercased() == "yes" }
        if let smart = driveInfo["smart_status"] as? String { s.smart = smart }

        // Mounted volumes people see in Finder.
        var volumes: [Volume] = []
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        for url in urls {
            guard let v = try? url.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity, total > 0 else { continue }
            volumes.append(Volume(path: url.path, name: v.volumeName ?? url.lastPathComponent,
                                  format: v.volumeLocalizedFormatDescription ?? "",
                                  capacity: Int64(total), free: v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0),
                                  isInternal: v.volumeIsInternal ?? false, isRemovable: v.volumeIsRemovable ?? false))
        }

        // Everything, labelled.
        var groups: [InfoGroup] = []
        groups.append(group("Startup volume", vol, order: volumeKeys))
        groups.append(group("Drive", disk, order: driveKeys))
        if !driveInfo.isEmpty { groups.append(group("System Information", driveInfo, order: nil)) }
        return (s, volumes, groups.filter { !$0.rows.isEmpty })
    }

    nonisolated private static let volumeKeys: [(String, String)] = [
        ("VolumeName", "Name"), ("MountPoint", "Mount point"), ("FilesystemUserVisibleName", "File system"),
        ("APFSContainerSize", "Container size"), ("APFSContainerFree", "Container free"), ("CapacityInUse", "Used by this volume"),
        ("Encryption", "Encrypted"), ("FileVault", "FileVault"), ("Sealed", "Sealed system volume"), ("APFSSnapshot", "Booted from snapshot"),
        ("Bootable", "Bootable"), ("WritableVolume", "Writable"), ("DeviceIdentifier", "Device"), ("APFSContainerReference", "Container"),
        ("RecoveryDeviceIdentifier", "Recovery"), ("DeviceBlockSize", "Block size"), ("VolumeAllocationBlockSize", "Allocation block"),
        ("AESHardware", "Hardware encryption"), ("SMARTStatus", "SMART status"),
    ]
    nonisolated private static let driveKeys: [(String, String)] = [
        ("MediaName", "Model"), ("TotalSize", "Capacity"), ("SMARTStatus", "SMART status"), ("SolidState", "Solid state"),
        ("BusProtocol", "Connection"), ("Internal", "Internal"), ("Removable", "Removable"), ("Ejectable", "Ejectable"),
        ("Content", "Partition scheme"), ("DeviceIdentifier", "Device"), ("DeviceBlockSize", "Block size"), ("MediaType", "Media type"),
    ]

    nonisolated private static func group(_ title: String, _ dict: [String: Any], order: [(String, String)]?) -> InfoGroup {
        var rows: [InfoGroup.Row] = []
        if let order {
            for (key, label) in order { if let v = text(key, dict[key]) { rows.append(.init(label: label, value: v)) } }
        } else {
            for key in dict.keys.sorted() where !key.hasPrefix("_") || key == "_controller" {
                guard let v = text(key, dict[key]) else { continue }
                let label = key == "_controller" ? "Controller"
                    : key.replacingOccurrences(of: "spnvme_", with: "").replacingOccurrences(of: "spsata_", with: "")
                        .replacingOccurrences(of: "_", with: " ").capitalizedFirst
                rows.append(.init(label: label, value: v))
            }
        }
        return InfoGroup(title: title, rows: rows)
    }

    nonisolated private static func text(_ key: String, _ value: Any?) -> String? {
        switch value {
        case let b as Bool: return b ? "Yes" : "No"
        case let n as NSNumber:
            let sizeKeys = ["Size", "Free", "Capacity", "size_in_bytes"]
            if sizeKeys.contains(where: { key.hasSuffix($0) }) || key == "CapacityInUse" {
                return ByteCountFormatter.string(fromByteCount: n.int64Value, countStyle: .file)
            }
            return n.stringValue
        case let s as String:
            guard !s.isEmpty else { return nil }
            if key == "Content" { return s == "GUID_partition_scheme" ? "GUID" : s }
            switch s.lowercased() { case "yes": return "Yes"; case "no": return "No"; default: return s }
        default: return nil
        }
    }
}
