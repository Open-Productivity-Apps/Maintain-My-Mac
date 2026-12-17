import SwiftUI

// Building blocks shared by the Battery and Disk pages: hairline grids of readings, care tips
// and "everything macOS reports".

/// One reading in a hairline grid: label, big value, a line of detail and an optional meter.
struct StatCell: View {
    let title: String
    let value: String
    var tint: Color = Theme.ink
    let detail: String
    var meter: Double? = nil
    var meterTint: Color = Theme.pressureGreen
    /// A good-to-bad scale under the value, in place of a plain meter.
    var scale: ScaleBar? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(1).foregroundStyle(.secondary)
            Text(value).font(Theme.display(24)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            if let scale { scale } else if let meter { MeterBar(fraction: meter, tint: meterTint, height: 4) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
        .background(Theme.canvas)
    }
}

/// A grid with 1-pt hairlines between cells. An incomplete last row is filled with the page
/// colour, so no line colour shows through.
struct HairlineGrid<Content: View>: View {
    let columns: Int
    let count: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1, alignment: .top), count: columns),
                  alignment: .leading, spacing: 1) {
            content()
            ForEach(0..<((columns - count % columns) % columns), id: \.self) { _ in
                Theme.canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(1)
        .background(Theme.line)
    }
}

/// "02 / CARE" with a line of explanation under it.
struct SectionTitle: View {
    let number: Int
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(number: number, text: title)
            Text(subtitle).font(.caption).foregroundStyle(Theme.faint)
        }
    }
}

/// A piece of advice that follows the readings.
struct CareTip: Identifiable {
    let id: String
    let icon: String
    let tint: Color
    let title: String
    let text: String
    var action: (title: String, run: () -> Void)? = nil
}

struct CareGrid: View {
    let tips: [CareTip]
    var body: some View {
        HairlineGrid(columns: 2, count: tips.count) {
            ForEach(tips) { tip in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: tip.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tip.tint)
                        .frame(width: 28, height: 28)
                        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tip.title).font(.system(size: 13, weight: .semibold))
                        Text(tip.text).font(.system(size: 12)).foregroundStyle(.secondary)
                            .lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let action = tip.action {
                            Button(action.title, action: action.run)
                                .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                                .padding(.top, 4)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                .background(Theme.canvas)
            }
        }
    }
}

/// Label–value lists, two columns of groups, values selectable for copying.
struct InfoGroupsGrid: View {
    let groups: [InfoGroup]
    var body: some View {
        HairlineGrid(columns: 2, count: groups.count) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title.uppercased()).font(Theme.mono(10.5, weight: .semibold)).tracking(1)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    ForEach(group.rows) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.label).font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer(minLength: 12)
                            Text(row.value).font(Theme.mono(11.5, weight: .medium)).multilineTextAlignment(.trailing)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1).padding(.horizontal, 14) }
                    }
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Theme.canvas)
            }
        }
    }
}

/// A ring that fills to a level, with the value in the middle.
struct RingGauge: View {
    let fraction: Double
    let value: String
    let caption: String
    var tint: Color = Theme.pressureGreen
    var size: CGFloat = 104
    var line: CGFloat = 9

    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: line)
            Circle().trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.8), value: fraction)
            VStack(spacing: 1) {
                Text(value).font(Theme.display(size * 0.2)).lineLimit(1).minimumScaleFactor(0.6)
                Text(caption.uppercased()).font(Theme.mono(size * 0.085, weight: .medium)).tracking(0.8).foregroundStyle(.secondary)
            }
            .padding(line * 1.6)
        }
        .frame(width: size, height: size)
    }
}

/// A grid cell built around a ring: title above, a line of detail below.
struct RingCell: View {
    let title: String
    let ring: RingGauge
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(1).foregroundStyle(.secondary)
            ring.frame(maxWidth: .infinity)
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(Theme.canvas)
    }
}

/// Horizontal bars against a common maximum: "DESIGN ████████ 4,382 mAh".
struct LevelBars: View {
    struct Bar: Identifiable { let label: String; let value: Double; let text: String; let tint: Color; var id: String { label } }
    let bars: [Bar]
    let maximum: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(bars) { bar in
                HStack(spacing: 12) {
                    Text(bar.label.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(0.9)
                        .foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Theme.line)
                            Rectangle().fill(bar.tint)
                                .frame(width: geo.size.width * (maximum > 0 ? min(1, bar.value / maximum) : 0))
                                .animation(.easeInOut(duration: 0.8), value: bar.value)
                        }
                    }
                    .frame(height: 10)
                    Text(bar.text).font(Theme.mono(11.5, weight: .semibold)).monospacedDigit()
                        .frame(width: 150, alignment: .trailing)
                }
            }
        }
    }
}

/// A line of square "LABEL value" chips: a device's model, firmware and the like.
struct SpecStrip: View {
    let rows: [InfoGroup.Row]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Text(row.label.uppercased()).font(Theme.mono(9.5, weight: .medium)).tracking(0.8).foregroundStyle(Theme.faint)
                    Text(row.value).font(Theme.mono(11, weight: .semibold)).textSelection(.enabled)
                }
                .padding(.horizontal, 9).frame(height: 26)
                .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            }
        }
    }
}

/// Everything macOS reports, folded away under the designed sections until asked for.
struct AllDetails: View {
    let number: Int
    let subtitle: String
    let groups: [InfoGroup]
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    SectionTitle(number: number, title: "All details", subtitle: subtitle)
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plainHand)
            if open { InfoGroupsGrid(groups: groups) }
        }
    }
}

/// Where a reading sits between good and bad: a gradient track with a marker at the value and
/// words at the ends, so nobody needs to know what a normal number is.
struct ScaleBar: View {
    let value: Double
    let range: ClosedRange<Double>
    /// Colours from the low end to the high end.
    let colors: [Color]
    let labels: [String]

    static let goodToBad = [Theme.pressureGreen, Theme.pressureGreen, Theme.pressureYellow, Theme.pressureRed]
    static let badToGood = [Theme.pressureRed, Theme.pressureYellow, Theme.pressureGreen, Theme.pressureGreen]
    static let temperature = [Theme.brand, Theme.pressureGreen, Theme.pressureGreen, Theme.pressureYellow, Theme.pressureRed]

    private var position: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(1, max(0, (value - range.lowerBound) / span)) : 0
    }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 5)
                        .opacity(0.9)
                    // The marker: a short post in the ink colour, so it reads on any part of the track.
                    Rectangle().fill(Theme.ink)
                        .frame(width: 3, height: 13)
                        .overlay(Rectangle().strokeBorder(Theme.canvas, lineWidth: 1))
                        .offset(x: max(0, min(geo.size.width - 3, geo.size.width * position - 1.5)))
                        .animation(.easeInOut(duration: 0.8), value: position)
                }
                .frame(height: 13)
            }
            .frame(height: 13)
            HStack {
                ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                    Text(label.uppercased()).font(Theme.mono(9, weight: .medium)).tracking(0.6).foregroundStyle(Theme.faint)
                    if i < labels.count - 1 { Spacer(minLength: 4) }
                }
            }
        }
    }
}
