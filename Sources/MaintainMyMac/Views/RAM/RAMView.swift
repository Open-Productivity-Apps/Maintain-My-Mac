import SwiftUI
import AppKit

extension ProcessCatalog.Severity {
    var color: Color {
        switch self {
        case .system: return Theme.systemColor
        case .normal: return Theme.pressureGreen
        case .watch: return Theme.cachesColor
        case .action: return Theme.pressureRed
        }
    }
    var label: String {
        switch self {
        case .system: return "System process"
        case .normal: return "Healthy"
        case .watch: return "Keep an eye on it"
        case .action: return "Action suggested"
        }
    }
    var icon: String {
        switch self {
        case .system: return "gearshape.fill"
        case .normal: return "checkmark.circle.fill"
        case .watch: return "eye.fill"
        case .action: return "exclamationmark.triangle.fill"
        }
    }
}

struct RAMView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: MemoryMonitor
    @State private var section: Section = .overview
    @State private var showFreeSheet = false

    enum Section: Hashable { case overview, leaks }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Segmented(items: [
                    .init(value: .overview, title: "Overview", icon: "chart.bar.xaxis"),
                    .init(value: .leaks, title: "Possible Leaks", icon: "drop.triangle")
                ], selection: $section)

                switch section {
                case .overview: overview
                case .leaks: leaks
                }
            }
            .padding(20)
        }
        .sheet(isPresented: $showFreeSheet) { FreeMemorySheet() }
        // Asked for from the menu bar or a notification, possibly before this page existed.
        .onAppear { if state.pendingFreeMemory { showFreeSheet = true; state.pendingFreeMemory = false } }
        .onChange(of: state.pendingFreeMemory) { _, pending in
            if pending { showFreeSheet = true; state.pendingFreeMemory = false }
        }
    }

    // MARK: Overview sub-tab

    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            summaryCard
            if memory.snapshot.swap > 0 { SwapInsight { showFreeSheet = true } }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    cardTitle("Memory in use", "Live — swap (red) extends past your installed RAM")
                    MemoryBar(snapshot: memory.snapshot)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    cardTitle("What's using memory", "App, wired, compressed and cached memory since launch")
                    MemoryCompositionChart(history: memory.history)
                }
            }
            analysisCard
            processCard(title: "Top Processes", procs: Array(memory.processes.prefix(30)))
        }
    }

    // MARK: Leaks sub-tab

    private var leaks: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { cardTitle("Live memory", "Updated every couple of seconds"); Spacer(); pressureChip }
                    MemoryLiveLine(history: memory.history, total: memory.snapshot.total)
                }
            }
            if memory.leakSuspects.isEmpty {
                Card {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 30)).foregroundStyle(Theme.pressureGreen)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("No leaks detected").font(.headline)
                            Text("Maintain My Mac watches every app's memory over time. Nothing is steadily climbing right now.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        cardTitle("Possible memory leaks", "These keep growing — quitting & reopening resets them")
                        ForEach(memory.leakSuspects) { proc in
                            ProcessRow(proc: proc, showTrend: true, onQuit: { quit(proc) }, onRelaunch: { relaunch(proc) })
                            if proc.id != memory.leakSuspects.last?.id { divider }
                        }
                    }
                }
            }
            if !memory.hogs.isEmpty { processCard(title: "Heavy Memory Users", procs: memory.hogs) }
        }
    }

    // MARK: Summary

    private var summaryCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        pressureChip
                        Text("\(Format.bytes(memory.snapshot.used)) used of \(Format.bytes(memory.snapshot.total))")
                            .font(Theme.display(22))
                        MeterBar(fraction: memory.snapshot.usedFraction, tint: memory.snapshot.pressure.color).frame(maxWidth: 340)
                    }
                    Spacer()
                    PillButton(title: "Free Up Memory", icon: "wind") { showFreeSheet = true }
                        .help("Frees RAM by quitting heavy or leaking apps — no password needed.")
                }
                HStack(spacing: 10) {
                    memStat("App", memory.snapshot.appMemory, Theme.appsColor, .app)
                    memStat("Wired", memory.snapshot.wired, Theme.systemColor, .wired)
                    memStat("Compressed", memory.snapshot.compressed, Theme.cachesColor, .compressed)
                    memStat("Cached", memory.snapshot.cached, Theme.documentsColor, .cached)
                    memStat("Swap", memory.snapshot.swap, Theme.pressureRed, .swap)
                }
            }
        }
    }

    private var analysisCard: some View {
        let first = memory.history.first, last = memory.history.last
        let mins = (first != nil && last != nil) ? max(1, Int(last!.timestamp.timeIntervalSince(first!.timestamp) / 60)) : 0
        let deltaUsed = Int64(last?.used ?? 0) - Int64(first?.used ?? 0)
        let topGrower = memory.processes.filter { $0.trendBytesPerSec > 0 }.max { $0.trendBytesPerSec < $1.trendBytesPerSec }
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                cardTitle("Analysis summary", mins > 0 ? "Observed for ~\(mins) min since launch" : "Collecting data…")
                bullet(deltaUsed >= 0 ? "arrow.up.right" : "arrow.down.right",
                       "Memory in use \(deltaUsed >= 0 ? "rose" : "fell") by \(Format.bytes(abs(deltaUsed)))" + (mins > 0 ? " this session." : "."),
                       deltaUsed > 500_000_000 ? Theme.cachesColor : Theme.pressureGreen)
                if memory.snapshot.swap > 0 {
                    bullet("internaldrive.fill", "\(Format.bytes(memory.snapshot.swap)) of swap is in use. macOS only shrinks swap as RAM frees up — quit heavy apps to reclaim it.", Theme.pressureRed)
                } else {
                    bullet("checkmark.circle.fill", "No swap in use — RAM is keeping up.", Theme.pressureGreen)
                }
                if let g = topGrower {
                    bullet("flame.fill", "\(g.name) is growing fastest (\(Format.ratePerMinute(g.trendBytesPerSec))).",
                           g.isLeakSuspect ? Theme.pressureRed : Theme.cachesColor)
                }
                bullet("memorychip", "\(memory.leakSuspects.count) possible leak\(memory.leakSuspects.count == 1 ? "" : "s") and \(memory.hogs.count) heavy app\(memory.hogs.count == 1 ? "" : "s") right now.", Theme.accent)
            }
        }
    }

    private func processCard(title: String, procs: [ProcessMemory]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                cardTitle(title, "Tap the info button to learn what each one is")
                ForEach(procs) { proc in
                    ProcessRow(proc: proc, showTrend: proc.trendBytesPerSec > 100_000, onQuit: { quit(proc) }, onRelaunch: { relaunch(proc) })
                    if proc.id != procs.last?.id { divider }
                }
            }
        }
    }

    private var pressureChip: some View {
        HStack(spacing: 7) {
            Circle().fill(memory.snapshot.pressure.color).frame(width: 9, height: 9)
            Text("Memory Pressure: \(memory.snapshot.pressure.label)").font(.system(size: 13, weight: .semibold))
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Rectangle().fill(memory.snapshot.pressure.color.opacity(0.14)))
    }

    private func memStat(_ title: String, _ value: UInt64, _ color: Color, _ term: MemoryTerm) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                HoverInfo(width: 350) { MemoryTermPopover(term: term) }
            }
            Text(Format.bytes(value)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            Rectangle().fill(Theme.tintGradient(color)).frame(height: 3).clipShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
    }

    private func cardTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }
    private func bullet(_ icon: String, _ text: String, _ tint: Color) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon).foregroundStyle(tint).font(.system(size: 13, weight: .semibold)).frame(width: 18)
            Text(text).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
    private var divider: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    // MARK: Actions

    private func quit(_ proc: ProcessMemory) {
        let ok = ProcessControl.quit(pid: proc.pid)
        memory.clearTracking(for: proc)
        state.notify(ok ? "Asked \(proc.name) to quit." : "\(proc.name) didn't respond to quit.", ok ? .success : .warning)
    }
    private func relaunch(_ proc: ProcessMemory) {
        Task {
            do { try await ProcessControl.relaunch(proc); memory.clearTracking(for: proc); state.notify("Relaunched \(proc.name).", .success) }
            catch { state.notify(error.localizedDescription, .error) }
        }
    }
}

// MARK: - Free Up Memory sheet (no password; quits or relaunches the apps holding memory)

private struct FreeMemorySheet: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: MemoryMonitor
    @Environment(\.dismiss) var dismiss
    @State private var apps: [AppMemoryGroup] = []
    @State private var loading = true
    @State private var selected: Set<pid_t> = []
    @State private var reopen = false
    @State private var working = false
    @State private var result: ProcessControl.FreeResult?

    /// Background apps above this are ticked by default; the frontmost app never is.
    private let preselectAbove: UInt64 = 400 * 1_048_576

    private var selectedApps: [AppMemoryGroup] { apps.filter { selected.contains($0.pid) } }
    private var reclaimable: UInt64 { selectedApps.reduce(0) { $0 + $1.footprint } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                GroupIcon(icon: "wind", tint: Theme.accent, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Free Up Memory").font(Theme.display(18))
                    Text("Quit or reopen the apps holding memory").font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                stat("App", memory.snapshot.appMemory, Theme.appsColor)
                stat("Compressed", memory.snapshot.compressed, Theme.cachesColor)
                stat("Swap", memory.snapshot.swap, Theme.pressureRed)
            }

            if let result {
                resultPanel(result)
            } else {
                Text("App and compressed memory, and most swap, belong to running apps. macOS frees it the moment an app quits; nothing can clear it while the app runs. Apps with unsaved work ask first.")
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                list
                Toggle(isOn: $reopen) {
                    Text("Reopen them afterwards (keeps them open with a fresh start; frees less)").font(.callout)
                }
                .toggleStyle(.checkbox)
            }

            HStack {
                if result == nil {
                    Text(selected.isEmpty ? "Select apps to free their memory" : "Frees up to \(Format.bytes(reclaimable))")
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if result == nil {
                    SelectAllButton(allSelected: !apps.isEmpty && selected.count == apps.count,
                                    isEmpty: loading || apps.isEmpty || working) { on in
                        selected = on ? Set(apps.map(\.pid)) : []
                    }
                    GhostButton(title: "Cancel") { dismiss() }
                    PillButton(title: working ? "Freeing…" : (reopen ? "Reopen Apps" : "Quit Apps"), icon: "wind") { freeNow() }
                        .disabled(selected.isEmpty || working)
                } else {
                    PillButton(title: "Done") { dismiss() }
                }
            }
        }
        .padding(22).frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)   // the sheet follows its content, with no empty bands
        .background(AppBackground())
        .focusEffectDisabled()
        .modifier(FittedSheet())
        .task { await load() }
    }

    private var list: some View {
        Group {
            if loading {
                ProgressView("Measuring apps…").frame(maxWidth: .infinity).frame(height: 240)
            } else if apps.isEmpty {
                Text("No apps that can be quit are running.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 120)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(apps) { app in row(app) }
                    }
                }
                .frame(height: 260)
                .modifier(Panel(cornerRadius: 10))
            }
        }
    }

    private func row(_ app: AppMemoryGroup) -> some View {
        HoverRow(selected: selected.contains(app.pid)) {
            HStack(spacing: 10) {
                DSCheck(isOn: selected.contains(app.pid)) {
                    if selected.contains(app.pid) { selected.remove(app.pid) } else { selected.insert(app.pid) }
                }
                FileIcon(path: app.bundlePath, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(app.name).lineLimit(1)
                        if app.isLeakSuspect { Chip(text: "Growing", tint: Theme.pressureRed) }
                        if app.isActive { Chip(text: "In use") }
                    }
                    if app.helpers > 0 {
                        Text("plus \(app.helpers) helper process\(app.helpers == 1 ? "" : "es")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(Format.bytes(app.footprint)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ title: String, _ bytes: UInt64, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Eyebrow(text: title)
            Text(Format.bytes(bytes)).font(Theme.display(17)).monospacedDigit()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel(cornerRadius: 10))
        .overlay(alignment: .bottom) { Rectangle().fill(tint).frame(height: 2).padding(.horizontal, 12) }
    }

    private func resultPanel(_ r: ProcessControl.FreeResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(text: r.quit == 0 ? "Nothing closed" : "Closed \(r.quit) app\(r.quit == 1 ? "" : "s")")
            Text(r.used > 0 ? "Freed \(Format.bytes(r.used))" : "Memory use didn't drop yet")
                .font(Theme.display(28)).tracking(-0.5)
            HStack(spacing: 18) {
                delta("App memory", r.appMemory)
                delta("Compressed", r.compressed)
                delta("Swap", r.swap)
            }
            if r.quit > 0 && r.used == 0 {
                Text("An app may still be closing or waiting for you to save a document. The numbers above update live.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel(cornerRadius: 12))
    }

    private func delta(_ title: String, _ bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(bytes > 0 ? "−\(Format.bytes(bytes))" : "no change")
                .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .foregroundStyle(bytes > 0 ? Theme.pressureGreen : .secondary)
        }
    }

    private func load() async {
        let running = AppMemoryGroup.quittableApps()
        var processes = memory.processes
        if processes.isEmpty {
            let apps = ProcessSampler.runningApps()
            processes = await Task.detached { ProcessSampler.sample(apps: apps) }.value
        }
        let found = await Task.detached { AppMemoryGroup.groups(apps: running, processes: processes) }.value
        apps = found
        selected = Set(found.filter { !$0.isActive && ($0.footprint >= preselectAbove || $0.isLeakSuspect) }.map(\.pid))
        loading = false
    }

    private func freeNow() {
        guard !selectedApps.isEmpty, !working else { return }
        working = true
        let targets = selectedApps, reopen = reopen
        Task {
            let r = await ProcessControl.freeMemory(quitting: targets, relaunch: reopen)
            for app in targets {
                memory.clearTracking(for: ProcessMemory(pid: app.pid, name: app.name, bundleID: app.bundleID, footprint: 0, isApp: true))
            }
            working = false
            withAnimation(.easeInOut(duration: 0.25)) { result = r }
            state.notify(r.used > 0 ? "Freed \(Format.bytes(r.used)) · compressed −\(Format.bytes(r.compressed))" : "Apps closed; memory will settle shortly", .success)
        }
    }
}

// MARK: - Process row with explanation popover

private struct ProcessRow: View {
    let proc: ProcessMemory
    let showTrend: Bool
    let onQuit: () -> Void
    let onRelaunch: () -> Void
    @State private var showInfo = false

    private var explanation: ProcessCatalog.Explanation { ProcessCatalog.describe(proc) }
    private var iconPath: String? {
        guard let b = proc.bundleID,
              let url = NSRunningApplication.runningApplications(withBundleIdentifier: b).first?.bundleURL else { return nil }
        return url.path
    }

    var body: some View {
        HStack(spacing: 11) {
            if let iconPath { FileIcon(path: iconPath, size: 28) }
            else { Image(systemName: proc.isApp ? "app.fill" : "gearshape.fill").foregroundStyle(proc.isApp ? Theme.accent : .secondary).frame(width: 28, height: 28) }
            VStack(alignment: .leading, spacing: 2) {
                Text(proc.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(explanation.severity.color).frame(width: 6, height: 6)
                    Text(explanation.severity.label).font(.caption2).foregroundStyle(.secondary)
                    if showTrend && proc.trendBytesPerSec > 100_000 {
                        Text("· \(Format.ratePerMinute(proc.trendBytesPerSec))").font(.caption2)
                            .foregroundStyle(proc.isLeakSuspect ? Theme.pressureRed : .secondary)
                    }
                }
            }
            Spacer()
            Text(Format.bytes(proc.footprint)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
            IconButton(icon: "info.circle", help: "What is this?") { showInfo = true }
                .popover(isPresented: $showInfo, arrowEdge: .trailing) {
                    ProcessInfoCard(proc: proc, explanation: explanation, onQuit: onQuit, onRelaunch: onRelaunch)
                }
        }
        .padding(.vertical, 3)
    }
}

private struct ProcessInfoCard: View {
    let proc: ProcessMemory
    let explanation: ProcessCatalog.Explanation
    let onQuit: () -> Void
    let onRelaunch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: explanation.severity.icon).foregroundStyle(explanation.severity.color).font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(proc.name).font(.headline)
                    Text("PID \(proc.pid) · \(Format.bytes(proc.footprint))").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(explanation.summary).font(.callout)
            Label(explanation.advice, systemImage: "lightbulb.fill").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Image(systemName: explanation.severity.icon).foregroundStyle(explanation.severity.color)
                Text(explanation.severity.label).font(.caption).fontWeight(.semibold).foregroundStyle(explanation.severity.color)
            }
            if proc.isApp && explanation.severity != .system {
                HStack {
                    GhostButton(title: "Quit", icon: "xmark") { onQuit() }
                    PillButton(title: "Quit & Reopen", icon: "arrow.clockwise") { onRelaunch() }
                }
            }
        }
        .padding(18).frame(width: 320)
    }
}

// MARK: - Memory term explainers (hover, with a little animation)

enum MemoryTerm { case app, wired, compressed, cached, swap }

/// What a memory reading means, with a small moving picture of it. Uses your own running apps'
/// icons where it can. Stays still when reduced motion is on.
private struct MemoryTermPopover: View {
    let term: MemoryTerm

    private var info: (title: String, color: Color, text: String) {
        switch term {
        case .app: return ("App Memory", Theme.appsColor, "RAM your apps are using for their own data right now. Quitting an app gives its share straight back.")
        case .wired: return ("Wired Memory", Theme.systemColor, "Locked in place by macOS for itself and its drivers. It can't be moved, compressed or freed while the Mac runs.")
        case .compressed: return ("Compressed", Theme.cachesColor, "Memory apps aren't touching right now, squeezed down so more fits in RAM. Faster than swapping it to disk.")
        case .cached: return ("Cached Files", Theme.documentsColor, "Files kept in RAM so they open instantly. macOS hands this space to apps the moment they need it, so it isn't really in use.")
        case .swap: return ("Swap", Theme.pressureRed, "Memory moved out to the disk because RAM was full. The disk is far slower than RAM, which is why a Mac slows down when swap grows.")
        }
    }

    /// Icons of a few running apps, for the pictures.
    private var appIcons: [NSImage] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .prefix(4)
            .compactMap { $0.icon }
    }

    private var still: Bool { LiveTheme.a11y.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Rectangle().fill(info.color).frame(width: 10, height: 10)
                Text(info.title).font(.headline)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
                let t = still ? 0.35 : context.date.timeIntervalSinceReferenceDate
                picture(phase: (sin(t * 1.6) + 1) / 2, time: t)
                    .frame(height: 74)
                    .frame(maxWidth: .infinity)
                    .background(Theme.sunken)
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            }
            Text(info.text).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The RAM bar every picture is drawn in.
    private func ram<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("RAM").font(Theme.mono(8.5, weight: .semibold)).foregroundStyle(Theme.faint)
            HStack(spacing: 3) { content() }
                .padding(3)
                .frame(width: 190, height: 36, alignment: .leading)
                .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
        }
    }

    private func block(_ color: Color, _ width: CGFloat, icon: NSImage? = nil, symbol: String? = nil) -> some View {
        Rectangle().fill(color.opacity(0.85))
            .frame(width: max(0, width), height: 28)
            .overlay {
                if let icon, width > 20 { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                else if let symbol, width > 16 { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }
            }
            .clipped()
    }

    @ViewBuilder private func picture(phase p: Double, time t: Double) -> some View {
        let c = info.color
        let icons = appIcons
        switch term {
        case .app:
            // Your apps fill RAM; the last one quits and its share comes back.
            ram {
                ForEach(Array(icons.prefix(3).enumerated()), id: \.offset) { i, icon in
                    block(c, [46, 38, 30][i], icon: icon)
                }
                block(c, 34 * (1 - p), icon: icons.dropFirst(3).first ?? icons.first)
                    .opacity(1 - p * 0.6)
            }
        case .wired:
            // macOS's own blocks, pinned with a lock; the rest of RAM moves around them.
            HStack(spacing: 10) {
                ram {
                    block(c, 52, symbol: "lock.fill")
                    block(Theme.appsColor, 60 + 30 * p)
                    block(Theme.documentsColor, 40 - 20 * p)
                }
                Image(systemName: "gearshape.2.fill").font(.system(size: 20)).foregroundStyle(c)
                    .rotationEffect(.degrees(t * 40))
            }
        case .compressed:
            // An app's idle memory squeezes to make room.
            HStack(spacing: 8) {
                ram {
                    block(Theme.appsColor, 60, icon: icons.first)
                    block(c, 110 - 70 * p, symbol: "arrow.right.and.line.vertical.and.arrow.left")
                }
                VStack(spacing: 2) {
                    Text("\(Int(110 - 70 * p) * 2) MB").font(Theme.mono(10, weight: .semibold)).foregroundStyle(c)
                    Text("squeezed").font(.caption2).foregroundStyle(Theme.faint)
                }
            }
        case .cached:
            // Files wait in RAM; an app arrives and they make way.
            ram {
                block(Theme.appsColor, 40 + 80 * p, icon: icons.first)
                ForEach(["doc.fill", "photo.fill", "music.note"], id: \.self) { symbol in
                    block(c, 40 * (1 - p), symbol: symbol)
                }
            }
        case .swap:
            // RAM is full, so blocks travel out to the slower disk.
            HStack(spacing: 14) {
                ram {
                    block(Theme.appsColor, 70, icon: icons.first)
                    block(Theme.cachesColor, 60)
                    block(c, 40 * (1 - p))
                }
                ZStack {
                    Rectangle().fill(c.opacity(0.85)).frame(width: 14, height: 14)
                        .offset(x: -30 + 30 * p)
                        .opacity(p < 0.95 ? 1 : 0)
                    Image(systemName: "internaldrive.fill").font(.system(size: 26)).foregroundStyle(.secondary)
                        .offset(x: 16)
                }
                .frame(width: 60)
                Image(systemName: "tortoise.fill").font(.system(size: 14)).foregroundStyle(c)
            }
        }
    }
}

/// Sheets size to their content on macOS 15 and later (older versions keep the first size).
struct FittedSheet: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content.presentationSizing(.fitted) } else { content }
    }
}

/// Why swap is still there after freeing memory, and the two things that actually clear it.
private struct SwapInsight: View {
    let freeUp: () -> Void
    @State private var detail = SystemMetrics.swapDetail()
    @State private var confirmRestart = false

    var body: some View {
        let page = UInt64(vm_kernel_page_size)
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Why swap is still in use").font(.headline)
                        Text("\(Format.bytes(detail.used)) on disk in \(detail.files) swap file\(detail.files == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Since startup: \(Format.bytes(detail.pagesOut * page)) out · \(Format.bytes(detail.pagesIn * page)) back")
                        .font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                }
                Text("macOS only brings memory back from swap when the app that owns it uses it again. Quitting apps frees their swap at once, but what's left belongs to apps and background services still running, which rarely wake up, so it stays on disk. It does no harm while memory pressure is normal. Nothing can safely force it back into RAM; a restart clears it completely.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    PillButton(title: "Free Up Memory", icon: "wind", action: freeUp)
                    GhostButton(title: "Restart…", icon: "arrow.clockwise.circle") { confirmRestart = true }
                    Spacer()
                }
            }
        }
        .confirmationDialog("Restart your Mac to clear swap?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Restart…") {
                // macOS's own restart, which asks apps with unsaved work first.
                _ = NSAppleScript(source: "tell application \"System Events\" to restart")?.executeAndReturnError(nil)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save your work first. Apps with unsaved changes will ask before they quit.")
        }
        .onAppear { detail = SystemMetrics.swapDetail() }
    }
}
