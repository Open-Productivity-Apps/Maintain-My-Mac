import SwiftUI
import AppKit
import Charts

/// Battery: health as System Settings reports it, live charge and power, the apps draining it,
/// and care advice that follows the readings.
struct BatteryView: View {
    @EnvironmentObject var battery: BatteryMonitor
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            if let r = battery.reading {
                VStack(alignment: .leading, spacing: 26) {
                    header(r)
                    vitals(r)
                    power(r)
                    energy
                    powerSettings
                    care(r)
                    details(r)
                }
                .padding(.horizontal, 28).padding(.vertical, 24)
            } else {
                empty
            }
        }
        .onAppear {
            #if DEBUG
            if ScreenshotRenderer.isActive { return }
            #endif
            battery.attach()
        }
        .onDisappear {
            #if DEBUG
            if ScreenshotRenderer.isActive { return }
            #endif
            battery.detach()
        }
    }

    // MARK: Header

    private var needsService: Bool {
        battery.health.condition == .serviceRecommended || (maximum.map { $0 < 80 } ?? false)
    }
    private var maximum: Int? { battery.health.maximumCapacity ?? battery.reading?.computedMaximum }

    private func header(_ r: BatteryMonitor.Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(number: 0, text: "Overview / Battery")
                Spacer()
                Text(stateLine(r).uppercased()).font(Theme.mono(10.5)).tracking(1).foregroundStyle(.secondary)
            }
            if battery.health.condition == nil && battery.health.maximumCapacity == nil && maximum == nil {
                Headline(text: "Checking your", accent: "battery.")
            } else if needsService {
                Headline(text: "Your battery", accent: "needs service.")
            } else {
                Headline(text: "Your battery is", accent: "in good shape.")
            }
            Text(summary(r)).font(.system(size: 14)).foregroundStyle(.secondary)
        }
    }

    private func summary(_ r: BatteryMonitor.Reading) -> String {
        var parts: [String] = []
        if let maximum { parts.append("It holds \(maximum)% of the charge it did when new") }
        if let c = r.cycleCount {
            parts.append(r.designCycles.map { "has been through \(c) of its rated \($0.formatted()) charge cycles" } ?? "has \(c) charge cycles")
        }
        guard !parts.isEmpty else { return "Live readings from the battery's own gauge." }
        return parts.joined(separator: " and ") + "."
    }

    private func stateLine(_ r: BatteryMonitor.Reading) -> String {
        if r.isCharging { return r.minutesLeft.map { "Charging · full in \(Self.duration($0))" } ?? "Charging" }
        if r.onPower { return r.fullyCharged ? "Charged · on power adapter" : "On power adapter" }
        return r.minutesLeft.map { "On battery · \(Self.duration($0)) left" } ?? "On battery"
    }

    // MARK: Vitals grid

    private func vitals(_ r: BatteryMonitor.Reading) -> some View {
        let cycles = cycleFraction(r)
        return VStack(spacing: 0) {
            HairlineGrid(columns: 4, count: 4) {
                RingCell(title: "Charge",
                         ring: RingGauge(fraction: Double(r.percent) / 100, value: "\(r.percent)%",
                                         caption: r.isCharging ? "charging" : r.onPower ? "on power" : "on battery",
                                         tint: level(Double(r.percent), bad: 20, ok: 40)),
                         detail: r.currentCharge.map { "\($0.formatted()) mAh in the battery now" } ?? stateLine(r))
                RingCell(title: "Condition",
                         ring: RingGauge(fraction: maximum == nil && battery.health.condition == nil ? 0 : 1, value: conditionText,
                                         caption: "condition", tint: needsService ? Theme.pressureRed : Theme.pressureGreen),
                         detail: needsService ? "Holds less charge than new" : "Working as it should")
                RingCell(title: "Maximum capacity",
                         ring: RingGauge(fraction: Double(maximum ?? 0) / 100, value: maximum.map { "\($0)%" } ?? "—",
                                         caption: "of new", tint: level(Double(maximum ?? 100), bad: 80, ok: 90)),
                         detail: r.fullChargeCapacity.flatMap { full in r.designCapacity.map { "\(full.formatted()) of \($0.formatted()) mAh when full" } }
                            ?? "Of its capacity when new")
                RingCell(title: "Cycle count",
                         ring: RingGauge(fraction: cycles ?? 0, value: r.cycleCount.map { $0.formatted() } ?? "—",
                                         caption: r.designCycles.map { "of \($0.formatted())" } ?? "cycles",
                                         tint: (cycles ?? 0) > 0.8 ? Theme.pressureRed : (cycles ?? 0) > 0.5 ? Theme.pressureYellow : Theme.pressureGreen),
                         detail: "One cycle is a full charge's worth of use")
            }
            HairlineGrid(columns: 4, count: 4) {
                let watts = abs(r.watts ?? 0)
                StatCell(title: "Power", value: r.watts.map { String(format: "%.1f W", abs($0)) } ?? "—",
                         tint: watts > 20 ? Theme.pressureRed : watts > 12 ? Theme.pressureYellow : Theme.ink,
                         detail: (r.watts ?? 0) < 0 ? "Being drawn from the battery" : r.isCharging ? "Going into the battery" : "Battery is idle",
                         scale: ScaleBar(value: watts, range: 0...30, colors: ScaleBar.goodToBad, labels: ["Light", "Heavy"]))
                StatCell(title: r.isCharging ? "Until full" : "Time left", value: r.minutesLeft.map(Self.duration) ?? (r.onPower ? "On power" : "—"),
                         detail: r.isCharging ? "At the current charging rate" : r.onPower ? "Not draining" : "At the current rate",
                         scale: r.isCharging || r.onPower ? nil
                            : ScaleBar(value: Double(r.minutesLeft ?? 0), range: 0...600, colors: ScaleBar.badToGood, labels: ["Short", "10 h+"]))
                if let t = r.temperature {
                    StatCell(title: "Temperature", value: String(format: "%.0f °C", t),
                             tint: t > 40 ? Theme.pressureRed : t > 35 ? Theme.pressureYellow : Theme.ink,
                             detail: t > 40 ? "Too warm: let it cool" : t > 35 ? "Running warm" : "Comfortable",
                             scale: ScaleBar(value: t, range: 15...50, colors: ScaleBar.temperature, labels: ["Cool", "Normal", "Hot"]))
                } else {
                    StatCell(title: "Voltage", value: r.voltage.map { String(format: "%.2f V", $0) } ?? "—", detail: "Across the pack")
                }
                StatCell(title: "Charger", value: r.adapterWatts.map { "\($0) W" } ?? (r.onPower ? "Connected" : "None"),
                         detail: r.adapterName ?? (r.onPower ? "Power adapter" : "Not connected"))
            }
            .padding(.top, -1)
        }
    }

    /// Green when comfortably above `ok`, yellow between, red at or below `bad`.
    private func level(_ v: Double, bad: Double, ok: Double) -> Color {
        v <= bad ? Theme.pressureRed : v < ok ? Theme.pressureYellow : Theme.pressureGreen
    }

    // MARK: Power

    private func power(_ r: BatteryMonitor.Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(number: 1, title: "Power", subtitle: "Live from the battery's gauge while this page is open")
            HairlineGrid(columns: 2, count: 2) {
                chartCell("Power draw", now: r.watts.map { String(format: "%.1f W", abs($0)) } ?? "—") {
                    Chart(battery.history) { s in
                        AreaMark(x: .value("Time", s.date), y: .value("Watts", abs(s.watts)))
                            .foregroundStyle(.linearGradient(colors: [Theme.pressureRed.opacity(0.55), Theme.pressureYellow.opacity(0.35), Theme.pressureGreen.opacity(0.12)],
                                                             startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Time", s.date), y: .value("Watts", abs(s.watts)))
                            .foregroundStyle(Theme.ink.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    .chartYScale(domain: 0...max(15, (battery.history.map { abs($0.watts) }.max() ?? 0) * 1.25))
                }
                chartCell("Charge", now: "\(r.percent)%") {
                    Chart(battery.history) { s in
                        AreaMark(x: .value("Time", s.date), y: .value("Charge", s.percent))
                            .foregroundStyle(.linearGradient(colors: [Theme.pressureGreen.opacity(0.4), Theme.pressureGreen.opacity(0.05)],
                                                             startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Time", s.date), y: .value("Charge", s.percent))
                            .foregroundStyle(Theme.pressureGreen).lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    .chartYScale(domain: 0...100)
                }
            }
            if let design = r.designCapacity {
                VStack(alignment: .leading, spacing: 14) {
                    Text("CAPACITY IN MAH").font(Theme.mono(10.5, weight: .medium)).tracking(1).foregroundStyle(.secondary)
                    LevelBars(bars: [
                        .init(label: "When new", value: Double(design), text: "\(design.formatted()) mAh", tint: Theme.brand),
                        .init(label: "Full now", value: Double(r.fullChargeCapacity ?? 0),
                              text: r.fullChargeCapacity.map { "\($0.formatted()) mAh" } ?? "—",
                              tint: level(Double(maximum ?? 100), bad: 80, ok: 90)),
                        .init(label: "In it now", value: Double(r.currentCharge ?? 0),
                              text: r.currentCharge.map { "\($0.formatted()) mAh" } ?? "—", tint: level(Double(r.percent), bad: 20, ok: 40)),
                    ], maximum: Double(design))
                    if let model = battery.systemDetails.first(where: { $0.title == "Battery" }) {
                        SpecStrip(rows: model.rows).padding(.top, 4)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            }
        }
    }

    private func chartCell<C: View>(_ title: String, now: String, @ViewBuilder chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(1).foregroundStyle(.secondary)
                Spacer()
                Text(now).font(Theme.display(16))
            }
            if battery.history.count < 2 {
                Text("Collecting readings…").font(.caption).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, minHeight: 130)
            } else {
                chart()
                    .chartXAxis(.hidden)
                    .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(Theme.line); AxisValueLabel() } }
                    .frame(height: 130)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
    }

    // MARK: Power settings

    /// System Information's sleep and power settings, battery next to adapter.
    private var powerSettings: some View {
        let onBattery = battery.systemDetails.first { $0.title == "Power settings on battery" }?.rows ?? []
        let onAdapter = battery.systemDetails.first { $0.title == "Power settings on adapter" }?.rows ?? []
        let labels = (onBattery.map(\.label) + onAdapter.map(\.label)).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .filter { $0 != "Current power source" }
        return Group {
            if !labels.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(number: 3, title: "Power settings", subtitle: "How your Mac saves energy, on battery and on the adapter")
                    HairlineGrid(columns: 3, count: labels.count) {
                        ForEach(labels, id: \.self) { label in
                            let b = onBattery.first { $0.label == label }?.value
                            let a = onAdapter.first { $0.label == label }?.value
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Image(systemName: Self.settingIcon(label)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brand)
                                    Text(label.replacingOccurrences(of: " (min)", with: "")).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                }
                                HStack(spacing: 14) {
                                    settingValue("Battery", Self.settingText(label, b))
                                    settingValue("Adapter", Self.settingText(label, a))
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
                            .background(Theme.canvas)
                        }
                    }
                }
            }
        }
    }

    private func settingValue(_ source: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(source.uppercased()).font(Theme.mono(9, weight: .medium)).tracking(0.6).foregroundStyle(Theme.faint)
            Text(value).font(Theme.mono(11.5, weight: .semibold))
                .foregroundStyle(value == "On" || value == "Yes" ? Theme.pressureGreen : value == "—" ? Color.secondary : Theme.ink)
        }
    }

    private static func settingText(_ label: String, _ value: String?) -> String {
        guard let value else { return "—" }
        if label.hasSuffix("(min)") { return value == "0" ? "Never" : "\(value) min" }
        if label == "Hibernate mode" { return ["0": "Off", "3": "Safe sleep", "25": "Hibernate"][value] ?? value }
        if value == "1" { return "On" }
        if value == "0" { return "Off" }
        return value
    }

    private static func settingIcon(_ label: String) -> String {
        switch label {
        case let l where l.hasPrefix("Display"): return "display"
        case let l where l.hasPrefix("System sleep"): return "moon.zzz.fill"
        case let l where l.hasPrefix("Disk"): return "internaldrive"
        case "Hibernate mode": return "bed.double.fill"
        case "Wake for network access": return "wifi"
        case "Low Power Mode": return "leaf.fill"
        case "High Power Mode": return "bolt.fill"
        case "Prioritise network over sleep": return "network"
        case "Sleep on power button": return "power"
        case "Slightly dim on battery": return "sun.min.fill"
        default: return "gearshape"
        }
    }

    private var conditionText: String {
        switch battery.health.condition {
        case .normal?: return "Normal"
        case .serviceRecommended?: return "Service"
        case nil: return needsService ? "Service" : "—"
        }
    }

    private func cycleFraction(_ r: BatteryMonitor.Reading) -> Double? {
        guard let c = r.cycleCount, let d = r.designCycles, d > 0 else { return nil }
        return min(1, Double(c) / Double(d))
    }

    // MARK: Energy

    private var energy: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(number: 2, title: "Using significant energy",
                         subtitle: battery.energyApps.first?.watts ?? 0 > 0 ? "Measured over the last few seconds" : "By processor use over the last few seconds")
            VStack(spacing: 0) {
                if !battery.energyMeasured {
                    row { Text("Measuring…").foregroundStyle(.secondary) }
                } else if battery.energyApps.isEmpty {
                    row {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.pressureGreen)
                        Text("No app is using significant energy.").foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(battery.energyApps) { app in
                        row {
                            GroupIcon(icon: "app.fill", tint: Theme.appsColor, appPath: app.bundlePath, size: 26)
                            Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Spacer()
                            Text(app.watts > 0 ? String(format: "%.1f W", app.watts) : Format.percent(min(1, app.cpu)) + " CPU")
                                .font(Theme.mono(11.5, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                            Button("Quit") { _ = ProcessControl.quit(pid: app.pid) }
                                .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                        }
                    }
                }
            }
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
        }
        .padding(.top, 8)
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) { content() }
            .font(.system(size: 13))
            .padding(.horizontal, 14).frame(height: 48)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    // MARK: Care

    private func tips(_ r: BatteryMonitor.Reading) -> [CareTip] {
        var tips: [CareTip] = []
        if needsService {
            tips.append(CareTip(id: "service", icon: "wrench.and.screwdriver.fill", tint: Theme.pressureRed,
                            title: "Service recommended",
                            text: "It holds \(maximum.map { "\($0)%" } ?? "less") of its charge when new, so it runs down sooner. Apple or an authorised service provider can replace it; until then it's fine to keep using."))
        }
        if let f = cycleFraction(r), f >= 0.8, let c = r.cycleCount, let d = r.designCycles {
            tips.append(CareTip(id: "cycles", icon: "arrow.triangle.2.circlepath", tint: Theme.pressureYellow,
                            title: "Close to its rated cycles",
                            text: "\(c.formatted()) of \(d.formatted()) cycles used. Capacity drops faster from here; plan for a replacement."))
        }
        if let t = r.temperature, t > 35 {
            tips.append(CareTip(id: "heat", icon: "thermometer.sun.fill", tint: Theme.pressureYellow,
                            title: "Running warm",
                            text: String(format: "%.0f °C. Heat ages a battery fastest: keep the vents clear, and avoid charging on a bed, a sofa or in direct sun.", t)))
        }
        tips.append(CareTip(id: "optimized", icon: "bolt.badge.clock.fill", tint: Theme.pressureGreen,
                        title: "Keep Optimized Battery Charging on",
                        text: "macOS learns when you usually unplug and holds the charge at 80% until shortly before, which slows wear."))
        if r.onPower && r.fullyCharged {
            tips.append(CareTip(id: "plugged", icon: "powerplug.fill", tint: Theme.brand,
                            title: "Plugged in and full",
                            text: "That's fine: macOS stops charging when full. Running on battery now and then keeps the charge reading accurate."))
        }
        tips.append(CareTip(id: "lowpower", icon: "leaf.fill", tint: Theme.pressureGreen,
                        title: battery.lowPowerMode ? "Low Power Mode is on" : "Low Power Mode",
                        text: battery.lowPowerMode
                            ? "Your Mac is using less energy now: the screen is a little dimmer and background work slows down."
                            : "Lowers energy use when you need the battery to last: a little dimmer, a little slower, a lot longer."))
        return tips
    }

    private func care(_ r: BatteryMonitor.Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                SectionTitle(number: 4, title: "Care", subtitle: "What keeps this battery healthy, from its readings")
                Spacer()
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("Battery Settings", systemImage: "arrow.up.right")
                }
                .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
            }
            CareGrid(tips: tips(r))
        }
    }

    // MARK: Details

    /// Everything macOS reports: the gauge's live values, then System Information's sections.
    private func details(_ r: BatteryMonitor.Reading) -> some View {
        let live = BatteryMonitor.DetailGroup(title: "Live readings", rows: liveRows(r))
        let groups = [live] + battery.systemDetails
        return AllDetails(number: 5, subtitle: "Every value the battery's gauge and System Information report", groups: groups)
    }

    private func liveRows(_ r: BatteryMonitor.Reading) -> [BatteryMonitor.DetailGroup.Row] {
        typealias Row = BatteryMonitor.DetailGroup.Row
        var rows: [Row] = []
        func add(_ label: String, _ value: String?) { if let value { rows.append(Row(label: label, value: value)) } }
        add("Charge", "\(r.percent)%")
        add("Current charge", r.currentCharge.map { "\($0.formatted()) mAh" })
        add("Full-charge capacity", r.fullChargeCapacity.map { "\($0.formatted()) mAh" })
        add("Uncorrected maximum", r.rawMaxCapacity.map { "\($0.formatted()) mAh" })
        add("Design capacity", r.designCapacity.map { "\($0.formatted()) mAh" })
        add("Cycle count", r.cycleCount.map { c in r.designCycles.map { "\(c) of \($0.formatted())" } ?? "\(c)" })
        add("Voltage", r.voltage.map { String(format: "%.3f V", $0) })
        add("Current", r.amperage.map { String(format: "%.3f A", $0) })
        add("Instant current", r.instantAmperage.map { String(format: "%.3f A", $0) })
        add("Power", r.watts.map { String(format: "%.2f W", $0) })
        add("Temperature", r.temperature.map { String(format: "%.1f °C", $0) })
        add(r.isCharging ? "Time to full" : "Time to empty", r.minutesLeft.map(Self.duration))
        add("Power source", r.onPower ? "Power adapter" : "Battery")
        add("Charging", r.isCharging ? "Yes" : "No")
        add("Fully charged", r.fullyCharged ? "Yes" : "No")
        add("Critically low", r.atCriticalLevel ? "Yes" : "No")
        add("Charger", r.adapterWatts.map { "\($0) W" + (r.adapterName.map { " · \($0)" } ?? "") })
        add("Low Power Mode", battery.lowPowerMode ? "On" : "Off")
        add("Gauge", r.deviceName)
        return rows
    }

    // MARK: No battery

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "powerplug.fill").font(.system(size: 30)).foregroundStyle(.secondary)
            Text("This Mac runs on mains power").font(Theme.display(18))
            Text("There's no battery to look after.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}
