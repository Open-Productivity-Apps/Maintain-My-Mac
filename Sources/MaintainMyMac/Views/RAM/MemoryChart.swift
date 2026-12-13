import SwiftUI
import Charts

private let GiB = 1_073_741_824.0

/// A single **horizontal**, **live** memory bar. App / Wired / Compressed / Cached
/// fill up to the installed-RAM marker; swap extends past it in red. Updates in
/// place each tick — no scrolling time series.
struct MemoryBar: View {
    let snapshot: MemorySnapshot

    private struct Seg: Identifiable { let id: String; let value: Double; let color: Color }

    private var scale: Double { Double(max(snapshot.total, snapshot.total + snapshot.swap)) }

    private var segments: [Seg] {
        let app = Double(snapshot.appMemory), wired = Double(snapshot.wired)
        let comp = Double(snapshot.compressed), cached = Double(snapshot.cached)
        let total = Double(snapshot.total)
        let free = max(0, total - (app + wired + comp + cached))
        var segs = [
            Seg(id: "App", value: app, color: Theme.appsColor),
            Seg(id: "Wired", value: wired, color: Theme.systemColor),
            Seg(id: "Compressed", value: comp, color: Theme.cachesColor),
            Seg(id: "Cached", value: cached, color: Theme.documentsColor),
            Seg(id: "Free", value: free, color: Color.secondary.opacity(0.18))
        ]
        if snapshot.swap > 0 { segs.append(Seg(id: "Swap", value: Double(snapshot.swap), color: Theme.pressureRed)) }
        return segs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GeometryReader { geo in
                let w = geo.size.width
                let markerX = w * (Double(snapshot.total) / scale)
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(segments) { seg in
                            (seg.id == "Free" ? AnyView(Color.clear) : AnyView(Rectangle().fill(Theme.tintGradient(seg.color))))
                                .frame(width: max(0, w * seg.value / scale))
                        }
                    }
                    .frame(height: 30)
                    .background(Rectangle().fill(Color.secondary.opacity(0.12)))
                    .clipShape(Rectangle())

                    if snapshot.swap > 0 {
                        Rectangle().fill(Color.primary.opacity(0.7)).frame(width: 2, height: 40)
                            .offset(x: markerX - 1)
                        Text("Installed RAM")
                            .font(.caption2).foregroundStyle(.secondary)
                            .offset(x: min(markerX + 4, w - 80), y: -26)
                    }
                }
            }
            .frame(height: 30)
            .animation(.easeInOut(duration: 0.45), value: snapshot.used)
            .animation(.easeInOut(duration: 0.45), value: snapshot.swap)

            // Legend
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(segments) { seg in
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(seg.id == "Free" ? AnyShapeStyle(Color.secondary.opacity(0.3)) : AnyShapeStyle(Theme.tintGradient(seg.color)))
                            .frame(width: 11, height: 11)
                        Text(seg.id).font(.caption)
                        Text(Format.bytes(UInt64(seg.value))).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Stacked area of where memory goes (App / Wired / Compressed / Cached) over time.
struct MemoryCompositionChart: View {
    let history: [MemorySnapshot]

    private struct Point: Identifiable {
        let id = UUID(); let time: Date; let gb: Double; let kind: String
    }

    private var points: [Point] {
        history.flatMap { s in
            [("App", s.appMemory), ("Wired", s.wired), ("Compressed", s.compressed), ("Cached", s.cached)]
                .map { Point(time: s.timestamp, gb: Double($0.1) / GiB, kind: $0.0) }
        }
    }

    var body: some View {
        Chart(points) { p in
            AreaMark(x: .value("Time", p.time), y: .value("GB", p.gb))
                .foregroundStyle(by: .value("Kind", p.kind))
                .interpolationMethod(.monotone)
        }
        .chartForegroundStyleScale([
            "App": Theme.appsColor, "Wired": Theme.systemColor,
            "Compressed": Theme.cachesColor, "Cached": Theme.documentsColor
        ])
        .chartYAxis { AxisMarks(position: .leading) { v in
            AxisGridLine().foregroundStyle(.secondary.opacity(0.15))
            AxisValueLabel { if let g = v.as(Double.self) { Text("\(Int(g)) GB") } }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(.secondary.opacity(0.12))
            AxisValueLabel(format: .dateTime.hour().minute())
        } }
        .chartLegend(position: .top, alignment: .leading)
        .frame(height: 180)
    }
}

/// Compact live line of memory used — for the Leaks sub-tab.
struct MemoryLiveLine: View {
    let history: [MemorySnapshot]
    let total: UInt64
    var body: some View {
        Chart(history) { s in
            AreaMark(x: .value("Time", s.timestamp), y: .value("Used", Double(s.used) / GiB))
                .foregroundStyle(.linearGradient(colors: [(history.last?.pressure.color ?? Theme.accent).opacity(0.4), .clear],
                                                 startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Time", s.timestamp), y: .value("Used", Double(s.used) / GiB))
                .foregroundStyle(history.last?.pressure.color ?? Theme.accent)
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: 0...(Double(total) / GiB))
        .chartYAxis { AxisMarks(position: .leading) { v in
            AxisGridLine().foregroundStyle(.secondary.opacity(0.15))
            AxisValueLabel { if let g = v.as(Double.self) { Text("\(Int(g)) GB") } }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisValueLabel(format: .dateTime.hour().minute())
        } }
        .frame(height: 160)
    }
}
