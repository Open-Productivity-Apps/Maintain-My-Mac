import SwiftUI
import AppKit
import Charts

/// Storage: the startup disk's health (SMART), space, the drive behind it, every mounted volume,
/// care advice and everything `diskutil` and System Information report.
struct DiskView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var disk: DiskMonitor

    var body: some View {
        ScrollView {
            if let s = disk.summary {
                VStack(alignment: .leading, spacing: 26) {
                    header(s)
                    space(s)
                    HairlineGrid(columns: 4, count: 4) { cells(s) }
                    volumes
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .bottom) {
                            SectionTitle(number: 2, title: "Care", subtitle: "What keeps this disk healthy, from its readings")
                            Spacer()
                            Button { openDiskUtility() } label: { Label("Disk Utility", systemImage: "arrow.up.right") }
                                .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                        }
                        CareGrid(tips: tips(s))
                    }
                    AllDetails(number: 3, subtitle: "Every value diskutil and System Information report", groups: disk.details)
                }
                .padding(.horizontal, 28).padding(.vertical, 24)
            } else {
                ScanningView(tint: Theme.brand, title: "Reading the disk…", status: "")
                    .frame(maxWidth: .infinity, minHeight: 480)
            }
        }
        .onAppear {
            #if DEBUG
            if ScreenshotRenderer.isActive { return }
            #endif
            disk.load()
            if state.categories.isEmpty && !state.isScanningStorage { state.scanStorage() }
        }
    }

    // MARK: Header

    private func header(_ s: DiskMonitor.Summary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(number: 0, text: "Overview / Storage")
                Spacer()
                Text("\(Format.bytes(s.free)) free of \(Format.bytes(s.capacity))".uppercased())
                    .font(Theme.mono(10.5)).tracking(1).foregroundStyle(.secondary)
            }
            if s.smartFailing {
                Headline(text: "Your disk is", accent: "failing.")
            } else if s.usedFraction > 0.9 {
                Headline(text: "Your disk is", accent: "almost full.")
            } else {
                Headline(text: "Your disk is", accent: "healthy.")
            }
            Text(summaryLine(s)).font(.system(size: 14)).foregroundStyle(.secondary)
        }
    }

    private func summaryLine(_ s: DiskMonitor.Summary) -> String {
        var parts = ["\(s.volumeName) is \(Format.percent(s.usedFraction)) full"]
        if let model = s.model { parts.append("on \(model)") }
        var line = parts.joined(separator: " ")
        if let smart = s.smart { line += ". The drive's own self-check reports “\(smart)”" }
        return line + "."
    }

    // MARK: Readings

    @ViewBuilder private func cells(_ s: DiskMonitor.Summary) -> some View {
        StatCell(title: "Health", value: s.smart ?? "Unknown",
                 tint: s.smartFailing ? Theme.pressureRed : s.smart == nil ? Theme.ink : Theme.pressureGreen,
                 detail: s.smartFailing ? "Back up now and replace the drive" : "The drive's own self-check (SMART)",
                 scale: s.smart == nil ? nil : ScaleBar(value: s.smartFailing ? 0.95 : 0.05, range: 0...1,
                                                        colors: ScaleBar.goodToBad, labels: ["Healthy", "Failing"]))
        StatCell(title: "Drive", value: s.solidState == false ? "Hard disk" : "SSD",
                 detail: [s.model, s.trim.map { $0 ? "TRIM on" : "TRIM off" }].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? "Model not reported")
        StatCell(title: "Connection", value: s.isInternal ? "Internal" : "External", detail: s.connection ?? "—")
        StatCell(title: "FileVault", value: s.fileVault == true ? "On" : s.fileVault == false ? "Off" : "—",
                 tint: s.fileVault == false ? Theme.pressureYellow : s.fileVault == true ? Theme.pressureGreen : Theme.ink,
                 detail: s.fileVault == true ? "\(s.fileSystem), encrypted at rest" : "\(s.fileSystem), not encrypted")
    }

    // MARK: Space

    private struct Slice: Identifiable { let name: String; let bytes: Int64; let color: Color; var id: String { name } }

    /// A donut of used, purgeable and free space, and what the used space is made of.
    private func space(_ s: DiskMonitor.Summary) -> some View {
        let slices = [Slice(name: "Used", bytes: max(0, s.used - s.purgeable), color: s.usedFraction > 0.9 ? Theme.pressureRed : s.usedFraction > 0.8 ? Theme.pressureYellow : Theme.brand),
                      Slice(name: "Purgeable", bytes: s.purgeable, color: Theme.brand.opacity(0.45)),
                      Slice(name: "Free", bytes: s.free, color: Theme.line)]
        return HairlineGrid(columns: 2, count: 2) {
            HStack(spacing: 22) {
                Chart(slices) { slice in
                    SectorMark(angle: .value("Bytes", slice.bytes), innerRadius: .ratio(0.68), angularInset: 1)
                        .foregroundStyle(slice.color)
                }
                .chartLegend(.hidden)
                .frame(width: 150, height: 150)
                .overlay {
                    VStack(spacing: 1) {
                        Text(Format.percent(s.usedFraction)).font(Theme.display(22))
                        Text("USED").font(Theme.mono(9.5, weight: .medium)).tracking(0.8).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(slices) { slice in
                        HStack(spacing: 8) {
                            Rectangle().fill(slice.color).frame(width: 10, height: 10)
                                .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: slice.name == "Free" ? 1 : 0))
                            Text(slice.name.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(0.8).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(Format.bytes(slice.bytes)).font(Theme.mono(11.5, weight: .semibold)).monospacedDigit()
                        }
                    }
                    ScaleBar(value: s.usedFraction, range: 0...1, colors: ScaleBar.goodToBad, labels: ["Roomy", "80%", "Full"])
                        .padding(.top, 4)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .leading)
            .background(Theme.canvas)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("WHAT'S USING IT").font(Theme.mono(10.5, weight: .medium)).tracking(1).foregroundStyle(.secondary)
                    Spacer()
                    if state.isScanningStorage { ProgressView().controlSize(.small) }
                }
                let cats = state.categories.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
                let total = max(1, cats.reduce(0) { $0 + $1.bytes })
                GeometryReader { geo in
                    HStack(spacing: 1) {
                        ForEach(cats) { c in
                            Rectangle().fill(c.color).frame(width: max(2, geo.size.width * CGFloat(c.bytes) / CGFloat(total)))
                        }
                    }
                }
                .frame(height: 14)
                .background(Theme.line)
                .animation(.easeInOut(duration: 0.6), value: cats.map(\.bytes))
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                    ForEach(cats.prefix(8)) { c in
                        HStack(spacing: 6) {
                            Rectangle().fill(c.color).frame(width: 8, height: 8)
                            Text(c.name).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(Format.bytes(c.bytes)).font(Theme.mono(10.5, weight: .semibold)).monospacedDigit()
                        }
                    }
                }
                if cats.isEmpty {
                    Text(state.isScanningStorage ? "Measuring folders…" : "Not measured yet")
                        .font(.caption).foregroundStyle(Theme.faint)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            .background(Theme.canvas)
        }
    }

    // MARK: Volumes

    private var volumes: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(number: 1, title: "Volumes", subtitle: "Everything mounted that Finder shows")
            VStack(spacing: 0) {
                ForEach(disk.volumes) { v in
                    HStack(spacing: 12) {
                        Image(systemName: v.isInternal ? "internaldrive.fill" : v.isRemovable ? "externaldrive.fill" : "externaldrive.connected.to.line.below.fill")
                            .font(.system(size: 14)).foregroundStyle(Theme.brand)
                            .frame(width: 28, height: 28)
                            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(v.format)\(v.isInternal ? "" : " · external")").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(width: 220, alignment: .leading)
                        MeterBar(fraction: v.usedFraction, tint: v.usedFraction > 0.9 ? Theme.pressureRed : Theme.brand, height: 5)
                        Text("\(Format.bytes(v.free)) free of \(Format.bytes(v.capacity))")
                            .font(Theme.mono(11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 190, alignment: .trailing)
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: v.path)) } label: { Image(systemName: "arrow.up.right") }
                            .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                            .help("Open in Finder")
                    }
                    .padding(.horizontal, 14).frame(height: 56)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                }
            }
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
        }
    }

    // MARK: Care

    private func tips(_ s: DiskMonitor.Summary) -> [CareTip] {
        var tips: [CareTip] = []
        if s.smartFailing {
            tips.append(CareTip(id: "smart", icon: "exclamationmark.triangle.fill", tint: Theme.pressureRed,
                                title: "Back up now",
                                text: "The drive reports that it's failing. Copy what matters to another disk with Time Machine today, then have the drive replaced.",
                                action: ("Time Machine", { open("x-apple.systempreferences:com.apple.Time-Machine-Settings.extension") })))
        }
        if s.usedFraction > 0.85 {
            tips.append(CareTip(id: "space", icon: "externaldrive.badge.minus", tint: Theme.pressureYellow,
                                title: "Make room",
                                text: "Only \(Format.bytes(s.free)) is free. macOS needs space for updates, memory swap and snapshots, and slows down when it runs short.",
                                action: ("Clean System Junk", { state.selectedTab = .junk })))
        }
        tips.append(CareTip(id: "free", icon: "chart.bar.fill", tint: Theme.brand,
                            title: "Keep 10–15% free",
                            text: "SSDs stay fast and wear evenly with headroom. Large & Old Files shows what takes the most space.",
                            action: ("Large & Old Files", { state.selectedTab = .clutter })))
        if s.fileVault == false {
            tips.append(CareTip(id: "filevault", icon: "lock.fill", tint: Theme.pressureYellow,
                                title: "Turn on FileVault",
                                text: "It encrypts everything on the disk, so a lost or stolen Mac doesn't give away your files.",
                                action: ("FileVault Settings", { open("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?FileVault") })))
        }
        if s.solidState != false, s.trim == false {
            tips.append(CareTip(id: "trim", icon: "scissors", tint: Theme.pressureYellow,
                                title: "TRIM is off",
                                text: "Third-party SSDs need it switched on to stay fast. Run “sudo trimforce enable” in Terminal; the Mac restarts."))
        }
        tips.append(CareTip(id: "firstaid", icon: "stethoscope", tint: Theme.pressureGreen,
                            title: "First Aid when something's off",
                            text: "If files act up or the Mac won't save, Disk Utility's First Aid checks and repairs the file system.",
                            action: ("Open Disk Utility", { openDiskUtility() })))
        return tips
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    private func openDiskUtility() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.DiskUtility") {
            NSWorkspace.shared.open(url)
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
