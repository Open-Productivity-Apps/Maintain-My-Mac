import SwiftUI

/// The horizontal segmented capacity bar, modeled on the one in
/// System Settings ▸ General ▸ Storage.
struct StorageBar: View {
    let volume: VolumeInfo
    let categories: [StorageCategory]
    var onSelect: ((StorageCategory) -> Void)? = nil

    private var segments: [StorageCategory] {
        // Append free space as the trailing segment.
        var segs = categories.filter { $0.bytes > 0 }
        let free = max(0, volume.available)
        segs.append(StorageCategory(id: "free", name: "Free", bytes: free, colorHint: .free, systemImage: "circle"))
        return segs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(volume.name).font(.headline)
                Spacer()
                Text("\(Format.bytes(volume.available)) available of \(Format.bytes(volume.total))")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                let total = max(1, Double(volume.total))
                HStack(spacing: 1.5) {
                    ForEach(segments) { seg in
                        seg.color
                            .frame(width: max(0, geo.size.width * (Double(seg.bytes) / total)))
                    }
                }
                .clipShape(Rectangle())
            }
            .frame(height: 22)

            // Legend (tap a category to drill into it)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(segments) { seg in
                    let selectable = onSelect != nil && seg.id != "free"
                    Button {
                        if selectable { onSelect?(seg) }
                    } label: {
                        HStack(spacing: 6) {
                            Rectangle().fill(seg.color).frame(width: 11, height: 11)
                            Text(seg.name).font(.caption)
                            Text(Format.bytes(seg.bytes)).font(.caption).foregroundStyle(.secondary)
                            if selectable { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint) }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3).padding(.horizontal, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plainHand)
                    .disabled(!selectable)
                }
            }
        }
    }
}
