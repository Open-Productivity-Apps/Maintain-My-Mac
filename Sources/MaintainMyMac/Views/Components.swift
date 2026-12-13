import SwiftUI
import AppKit

/// Renders the real Finder icon for a file/app path.
struct FileIcon: View {
    let path: String
    var size: CGFloat = 32
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// Small labeled metric used on the overview and headers.
struct StatTile: View {
    let title: String
    let value: String
    var systemImage: String
    var tint: Color = Theme.accent
    var caption: String? = nil

    var body: some View {
        Card(padding: 16, cornerRadius: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    IconBox(icon: systemImage, tint: tint, size: 28)
                    Eyebrow(text: title)
                }
                Text(value).font(Theme.display(24))
                    .contentTransition(.numericText())
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// A button styled as the primary call to action.
struct PrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = Theme.accent
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .fixedSize()
        }
        .buttonStyle(CraftButtonStyle(kind: .primary(tint == Theme.pressureRed ? tint : nil)))
    }
}

struct EmptyHint: View {
    let systemImage: String
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 38))
                .foregroundStyle(.tertiary)
            Text(title).font(.headline).foregroundStyle(.secondary)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// A circular progress ring gauge.
struct Gauge: View {
    var fraction: Double
    var tint: Color
    var label: String
    var sublabel: String

    private var clamped: Double { max(0.001, min(1, fraction)) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.14), lineWidth: 12)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(gradient: Gradient(colors: [tint.opacity(0.65), tint]),
                                    center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)),
                    style: StrokeStyle(lineWidth: 12, lineCap: .butt)
                )
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: clamped)
            VStack(spacing: 2) {
                Text(label).font(Theme.display(30))
                    .contentTransition(.numericText())
                Text(sublabel).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 158, height: 158)
        .padding(8)
    }
}
