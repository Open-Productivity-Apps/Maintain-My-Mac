import Foundation

enum Format {
    static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f
    }()

    static func bytes(_ value: Int64) -> String {
        byteFormatter.string(fromByteCount: value)
    }

    static func bytes(_ value: UInt64) -> String {
        byteFormatter.string(fromByteCount: Int64(clamping: value))
    }

    /// Compact "12.3 GB" style without rounding artifacts for the storage bar legend.
    static func compactBytes(_ value: Int64) -> String {
        byteFormatter.string(fromByteCount: value)
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", max(0, min(1, fraction)) * 100)
    }

    static func relativeDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: date, relativeTo: Date())
    }

    static func ratePerMinute(_ bytesPerSecond: Double) -> String {
        let perMin = bytesPerSecond * 60
        let sign = perMin >= 0 ? "+" : "−"
        return "\(sign)\(bytes(Int64(abs(perMin))))/min"
    }
}
