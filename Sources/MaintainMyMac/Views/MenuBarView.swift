import SwiftUI
import AppKit

/// Content of the menu bar panel — live vitals plus quick actions.
struct MenuBarView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: MemoryMonitor
    @EnvironmentObject var stats: SystemStatsMonitor
    @EnvironmentObject var battery: BatteryMonitor

    var body: some View {
        ZStack {
            Theme.canvas
            VStack(alignment: .leading, spacing: 14) {
                header

                HStack(spacing: 10) {
                    tile(icon: "cpu", tint: cpuTint, title: "CPU", value: Format.percent(stats.cpu)) {
                        Sparkline(values: stats.cpuHistory, tint: cpuTint).frame(height: 22)
                    }
                    tile(icon: "memorychip.fill", tint: memory.snapshot.pressure.color, title: "Memory",
                         value: Format.percent(memory.snapshot.usedFraction)) {
                        MeterBar(fraction: memory.snapshot.usedFraction, tint: memory.snapshot.pressure.color, height: 6)
                            .frame(height: 22, alignment: .center)
                    }
                }
                HStack(spacing: 10) {
                    tile(icon: "internaldrive.fill", tint: Theme.brand, title: "Free",
                         value: Format.bytes(state.volume.available)) {
                        MeterBar(fraction: state.volume.usedFraction, tint: Theme.brand, height: 6).frame(height: 22)
                    }
                    tile(icon: "arrow.up.arrow.down", tint: Theme.downloadsColor, title: "Network", value: "") {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(rate(stats.downBytesPerSec), systemImage: "arrow.down").font(.system(size: 11, weight: .medium))
                            Label(rate(stats.upBytesPerSec), systemImage: "arrow.up").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                    }
                }

                if let b = stats.battery {
                    Button { WindowRouter.showMain(tab: .battery) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Image(systemName: b.charging ? "battery.100.bolt" : batteryIcon(b.percent))
                                    .foregroundStyle(b.percent < 20 && !b.onAC ? Theme.pressureRed : Theme.pressureGreen)
                                Text("Battery \(b.percent)%").font(.system(size: 12, weight: .semibold))
                                Spacer()
                                Text(batteryNote(b)).font(.caption).foregroundStyle(.secondary)
                            }
                            if let health = batteryHealth {
                                Text(health.text).font(.caption)
                                    .foregroundStyle(health.warn ? Theme.pressureRed : .secondary)
                                    .padding(.leading, 26)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plainHand)
                    .help("Open Battery")
                }

                if memory.snapshot.swap > 0 || !memory.leakSuspects.isEmpty || !state.threats.threats.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        if !state.threats.threats.isEmpty {
                            Label("\(state.threats.threats.count) item(s) flagged by Threat Check", systemImage: "exclamationmark.shield.fill")
                                .foregroundStyle(Theme.pressureRed)
                        }
                        if memory.snapshot.swap > 0 {
                            Label("\(Format.bytes(memory.snapshot.swap)) swap in use", systemImage: "exclamationmark.circle.fill")
                                .foregroundStyle(Theme.cachesColor)
                        }
                        if !memory.leakSuspects.isEmpty {
                            Label("\(memory.leakSuspects.count) possible memory leak(s)", systemImage: "drop.triangle.fill")
                                .foregroundStyle(Theme.cachesColor)
                        }
                    }
                    .font(.caption)
                }

                Divider().opacity(0.4)

                HStack(spacing: 6) {
                    PillButton(title: "Checkup", icon: "sparkles") {
                        WindowRouter.showMain(tab: .checkup)
                        if !state.isCheckingUp { Task { await state.runCheckupScan() } }
                    }
                    GhostButton(title: "Free RAM", icon: "wind") { openApp(); state.requestFreeMemory() }
                    Spacer()
                    IconButton(icon: "macwindow", help: "Open Maintain My Mac") { openApp() }
                    IconButton(icon: "power", help: "Quit") { NSApp.terminate(nil) }
                }
            }
            .padding(16)
        }
        .frame(width: 340)
        .onAppear { memory.attach(); battery.attach() }      // live readings while the panel is open
        .onDisappear { memory.detach(); battery.detach() }
    }

    private var header: some View {
        HStack(spacing: 9) {
            AppMark(size: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text("Maintain My Mac").font(.system(size: 14, weight: .bold))
                Text("Up \(uptime)").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(memory.snapshot.pressure.color).frame(width: 8, height: 8)
                Text(memory.snapshot.pressure.label).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var cpuTint: Color {
        stats.cpu > 0.85 ? Theme.pressureRed : stats.cpu > 0.6 ? Theme.pressureYellow : Theme.developerColor
    }

    private func tile<Content: View>(icon: String, tint: Color, title: String, value: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(value).font(.system(size: 12, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(Color.primary.opacity(0.045)))
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
    }

    private func rate(_ bps: Double) -> String { Format.bytes(Int64(bps)) + "/s" }

    private var uptime: String {
        let s = Int(stats.uptime)
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        return d > 0 ? "\(d)d \(h)h" : "\(h)h \(m)m"
    }

    /// "Normal · 79% capacity · 341 cycles", from the battery monitor once it has read them.
    private var batteryHealth: (text: String, warn: Bool)? {
        let max = battery.health.maximumCapacity ?? battery.reading?.computedMaximum
        let warn = battery.health.condition == .serviceRecommended || (max ?? 100) < 80
        var parts: [String] = []
        if let condition = battery.health.condition { parts.append(condition == .normal ? "Normal" : "Service recommended") }
        if let max { parts.append("\(max)% capacity") }
        if let cycles = battery.reading?.cycleCount { parts.append("\(cycles) cycles") }
        return parts.isEmpty ? nil : (parts.joined(separator: " · "), warn)
    }

    private func batteryIcon(_ p: Int) -> String {
        p > 87 ? "battery.100" : p > 62 ? "battery.75" : p > 37 ? "battery.50" : p > 12 ? "battery.25" : "battery.0"
    }

    private func batteryNote(_ b: SystemStatsMonitor.Battery) -> String {
        if b.charging { return "Charging" }
        if b.onAC { return "On power adapter" }
        if let m = b.minutesLeft { return "\(m / 60)h \(m % 60)m left" }
        return "On battery"
    }

    private func openApp() { WindowRouter.showMain() }
}

/// Tiny line chart for the CPU tile.
struct Sparkline: View {
    let values: [Double]
    let tint: Color
    var body: some View {
        GeometryReader { geo in
            let pts = values.suffix(40)
            if pts.count > 1 {
                let step = geo.size.width / CGFloat(pts.count - 1)
                let path = Path { p in
                    for (i, v) in pts.enumerated() {
                        let pt = CGPoint(x: CGFloat(i) * step, y: geo.size.height * (1 - CGFloat(min(1, max(0, v)))))
                        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                    }
                }
                path.stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            } else {
                Rectangle().fill(tint.opacity(0.2)).frame(height: 2).frame(maxHeight: .infinity)
            }
        }
    }
}

/// The app's own mark, as on its icon: "MM" on an ink tile with a red square for the full stop.
/// The tile stays dark in both appearances, like the icon in the Dock.
struct AppMark: View {
    var size: CGFloat = 38
    private static let ink = Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x14 / 255)
    private static let paper = Color(red: 0xf2 / 255, green: 0xf1 / 255, blue: 0xee / 255)
    private static let red = Color(red: 0xd6 / 255, green: 0x15 / 255, blue: 0x3f / 255)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).fill(Self.ink)
            HStack(alignment: .lastTextBaseline, spacing: size * 0.035) {
                Text("MM")
                    .font(.system(size: size * 0.37, weight: .bold).width(.expanded))
                    .tracking(-size * 0.015)
                    .foregroundStyle(Self.paper)
                Rectangle().fill(Self.red).frame(width: size * 0.1, height: size * 0.1)
            }
            .offset(y: size * 0.02)
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .strokeBorder(Color.white.opacity(0.14), lineWidth: max(0.5, size / 60)))
        .accessibilityHidden(true)
    }
}

/// A four-pointed star with concave sides.
struct SparkleShape: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY)
        let w = r.width / 2, h = r.height / 2
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - h))
        p.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + h), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x - w, y: c.y), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - h), control: c)
        p.closeSubpath()
        return p
    }
}
