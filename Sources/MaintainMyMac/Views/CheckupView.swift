import SwiftUI

/// One scan across every module, then one button that fixes what you leave switched on.
struct CheckupView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: MemoryMonitor
    @State private var confirm = false

    private var scanned: Bool { state.lastCheckup != nil }

    var body: some View {
        VStack(spacing: 0) {
            if !scanned && !state.isCheckingUp {
                intro
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        headline
                        grid
                    }
                    .padding(24)
                }
                bottomBar
            }
        }
        .confirmationDialog("Run the selected fixes?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Run") { Task { await state.runCheckupFixes() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(runSummary)
        }
    }

    // MARK: Intro

    private var intro: some View {
        VStack(spacing: 26) {
            Spacer()
            VStack(spacing: 12) {
                Eyebrow(text: "Checkup")
                Headline(text: greeting.text, accent: greeting.accent, size: 34, alignment: .center)
                Text("One scan checks for junk, threats, slowdowns, unused apps and clutter.\nYou choose what gets fixed.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                ForEach(Array(AppState.CheckupModule.allCases.enumerated()), id: \.element) { i, m in
                    VStack(spacing: 10) {
                        GroupIcon(icon: meta(m).icon, tint: meta(m).tint, size: 40)
                        Eyebrow(number: i + 1, text: meta(m).title)
                    }
                    .frame(width: 140).padding(.vertical, 16)
                    if i < AppState.CheckupModule.allCases.count - 1 { Rectangle().fill(Theme.line).frame(width: 1) }
                }
            }
            .fixedSize()
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            BigRoundButton(title: "Scan", tint: Theme.accent, size: 112) { Task { await state.runCheckupScan() } }
                .padding(.top, 4)
            HStack(spacing: 18) {
                miniGauge("Disk", Format.percent(state.volume.usedFraction) + " used", state.volume.usedFraction, Theme.brand)
                miniGauge("Memory", memory.snapshot.pressure.label, memory.snapshot.usedFraction, memory.snapshot.pressure.color)
            }
            .padding(.top, 6)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var greeting: (text: String, accent: String) {
        let h = Calendar.current.component(.hour, from: Date())
        let part = h < 12 ? "Good morning" : (h < 18 ? "Good afternoon" : "Good evening")
        return ("\(part).\nLet's check up on your", "Mac.")
    }

    private func miniGauge(_ title: String, _ value: String, _ fraction: Double, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Eyebrow(text: title)
                    Spacer(minLength: 12)
                    Text(value).font(.system(size: 12.5, weight: .semibold))
                }
                MeterBar(fraction: fraction, tint: tint, height: 3)
            }
            .frame(width: 210)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
    }

    // MARK: Results

    private var headline: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionRule(number: 1, text: state.isCheckingUp ? "Scanning" : "Checkup",
                        trailing: state.isCheckingUp ? nil : "Checked \(Format.relativeDate(state.lastCheckup))")
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Headline(text: headlineTitle.text, accent: headlineTitle.accent, size: 32)
                    Text(headlineSubtitle).foregroundStyle(.secondary)
                }
                Spacer()
                if state.isCheckingUp || state.isRunningCheckup { ProgressView().controlSize(.small) }
            }
        }
    }

    private var headlineTitle: (text: String, accent: String) {
        if state.isCheckingUp { return ("Checking your", "Mac…") }
        if state.isRunningCheckup { return ("Running", "fixes…") }
        return state.checkupInclude.isEmpty ? ("Your Mac looks", "good.") : ("Here's what can be", "improved.")
    }
    private var headlineSubtitle: String {
        if state.isCheckingUp { return "Each module fills in as it finishes." }
        if state.isRunningCheckup { return "This can take a moment." }
        return "Switch on what you want fixed, or open a module to review it item by item."
    }

    private struct Meta { let title: String; let icon: String; let tint: Color; let tab: SidebarTab }
    private func meta(_ m: AppState.CheckupModule) -> Meta {
        switch m {
        case .cleanup: return Meta(title: "Cleanup", icon: "trash.circle.fill", tint: Theme.cachesColor, tab: .junk)
        case .protection: return Meta(title: "Protection", icon: "shield.lefthalf.filled", tint: Theme.pressureGreen, tab: .threats)
        case .speed: return Meta(title: "Speed", icon: "gauge.with.dots.needle.67percent", tint: Theme.developerColor, tab: .maintenance)
        case .applications: return Meta(title: "Applications", icon: "square.grid.2x2.fill", tint: Theme.mediaColor, tab: .apps)
        case .files: return Meta(title: "Files", icon: "doc.on.doc.fill", tint: Theme.documentsColor, tab: .clutter)
        }
    }

    private func busy(_ m: AppState.CheckupModule) -> Bool {
        switch m {
        case .cleanup: return state.junk.isScanning || state.junk.isCleaning
        case .protection: return state.threats.isScanning || state.threats.isRemoving || state.privacy.isScanning
        case .speed: return state.maintenance.isRunning
        case .applications: return state.isScanningApps
        case .files: return state.clutter.isScanningLarge
        }
    }

    private func result(_ m: AppState.CheckupModule) -> (headline: String, detail: String, actionable: Bool) {
        switch m {
        case .cleanup:
            let s = state.junk.selectedSize
            return (s > 0 ? Format.bytes(s) : "All clean", s > 0 ? "of caches, logs and other junk" : "No junk worth removing", s > 0)
        case .protection:
            let high = state.threats.findings.filter { $0.level == .high }.count
            let med = state.threats.findings.filter { $0.level == .medium }.count
            let traces = state.privacy.itemCount
            if high > 0 { return ("\(high) high-risk item\(high == 1 ? "" : "s")", "Plus \(med) to review · \(traces) privacy traces", true) }
            if med > 0 { return ("\(med) item\(med == 1 ? "" : "s") to review", "No high-risk items · \(traces) privacy traces", false) }
            return ("No threats", "\(state.threats.checkedItems) startup items, \(state.threats.checkedApps) apps checked", false)
        case .speed:
            let sel = state.maintenance.selectedCount
            let login = state.loginItems.filter { !$0.isApple }.count
            return (sel > 0 ? "\(sel) task\(sel == 1 ? "" : "s") due" : "Up to date",
                    "\(login) login item\(login == 1 ? "" : "s") · memory \(memory.snapshot.pressure.label.lowercased())", sel > 0)
        case .applications:
            let unused = state.apps.filter { !$0.isSystem && ($0.lastUsed ?? .distantPast) < Date().addingTimeInterval(-90 * 86_400) }
            let size = unused.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return (unused.isEmpty ? "All in use" : "\(unused.count) unused app\(unused.count == 1 ? "" : "s")",
                    unused.isEmpty ? "Every app was opened in the last 3 months" : "\(Format.bytes(size)) · not opened for 3+ months", false)
        case .files:
            let old = state.clutter.largeFiles.filter { (FileOps.lastOpened($0.url) ?? $0.modified ?? Date()) < Date().addingTimeInterval(-180 * 86_400) }
            let total = state.clutter.largeFiles.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return ("\(state.clutter.largeFiles.count) large file\(state.clutter.largeFiles.count == 1 ? "" : "s")",
                    "\(Format.bytes(total)) total · \(old.count) untouched for 6+ months", false)
        }
    }

    /// The modules as one hairline grid, three across; the sixth cell shows disk and memory.
    private var grid: some View {
        let modules = AppState.CheckupModule.allCases
        return Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            ForEach(Array(stride(from: 0, to: modules.count + 1, by: 3)), id: \.self) { row in
                GridRow {
                    ForEach(row..<(row + 3), id: \.self) { i in
                        Group {
                            if i < modules.count { cell(modules[i]) } else { systemCell }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Theme.canvas)
                    }
                }
            }
        }
        .padding(1)
        .background(Theme.line)
    }

    private func cell(_ m: AppState.CheckupModule) -> some View {
        let meta = meta(m)
        let r = result(m)
        let included = state.checkupInclude.contains(m)
        let number = (AppState.CheckupModule.allCases.firstIndex(of: m) ?? 0) + 1
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                NumberBadge(number: number, tint: meta.tint)
                Text(meta.title.uppercased()).font(Theme.mono(10.5)).tracking(1).foregroundStyle(.secondary)
                Spacer()
                if busy(m) {
                    ProgressView().controlSize(.small)
                } else if r.actionable && m != .files {
                    DSToggle(isOn: Binding(get: { included }, set: { on in
                        if on { state.checkupInclude.insert(m) } else { state.checkupInclude.remove(m) }
                    }), tint: meta.tint)
                    .controlSize(.small)
                }
            }
            GroupIcon(icon: meta.icon, tint: meta.tint, size: 34)
            VStack(alignment: .leading, spacing: 5) {
                Text(busy(m) ? "Scanning…" : r.headline)
                    .font(Theme.display(22)).tracking(-0.4)
                    .foregroundStyle(r.actionable && !busy(m) ? meta.tint : .primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                Text(busy(m) ? " " : r.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Button { state.selectedTab = meta.tab } label: {
                HStack(spacing: 5) { Text("Review \(meta.title)"); Image(systemName: "arrow.up.right") }
                    .font(Theme.mono(10.5, weight: .semibold)).tracking(0.9).textCase(.uppercase)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plainHand)
        }
        .padding(18)
        .frame(minHeight: 214, alignment: .topLeading)
        // Switched on for the next Run: a bar of the module's colour along the top edge.
        .overlay(alignment: .top) { Rectangle().fill(included ? meta.tint : .clear).frame(height: 2) }
        .animation(.easeInOut(duration: 0.25), value: included)
    }

    private var systemCell: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("THIS MAC").font(Theme.mono(10.5)).tracking(1).foregroundStyle(.secondary)
                Spacer()
            }
            Spacer(minLength: 0)
            meter("Disk", Format.percent(state.volume.usedFraction) + " used", state.volume.usedFraction, Theme.brand)
            meter("Memory", memory.snapshot.pressure.label, memory.snapshot.usedFraction, memory.snapshot.pressure.color)
        }
        .padding(18)
        .frame(minHeight: 214, alignment: .topLeading)
    }

    private func meter(_ title: String, _ value: String, _ fraction: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Eyebrow(text: title)
                Spacer()
                Text(value).font(.system(size: 12.5, weight: .semibold))
            }
            MeterBar(fraction: fraction, tint: tint, height: 3)
        }
    }

    /// The modules whose switch is showing: the ones with something Run can fix.
    private var fixable: Set<AppState.CheckupModule> {
        Set(AppState.CheckupModule.allCases.filter { result($0).actionable && $0 != .files && !busy($0) })
    }

    private var runSummary: String {
        var lines: [String] = []
        if state.checkupInclude.contains(.cleanup) { lines.append("Remove \(Format.bytes(state.junk.selectedSize)) of junk") }
        if state.checkupInclude.contains(.protection) {
            let n = state.threats.findings.filter { $0.level == .high }.count
            lines.append("Move \(n) high-risk startup item\(n == 1 ? "" : "s") to the Trash")
        }
        if state.checkupInclude.contains(.speed) {
            let admin = state.maintenance.tasks.contains { $0.selected && $0.needsAdmin }
            lines.append("Run \(state.maintenance.selectedCount) maintenance task\(state.maintenance.selectedCount == 1 ? "" : "s")\(admin ? " (asks for your password)" : "")")
        }
        return lines.map { "• " + $0 }.joined(separator: "\n")
    }

    private var bottomBar: some View {
        ModuleBottomBar {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.checkupInclude.isEmpty ? "Nothing selected" : "\(state.checkupInclude.count) fix\(state.checkupInclude.count == 1 ? "" : "es") selected")
                    .font(Theme.display(15))
                Text("Last checkup \(Format.relativeDate(state.lastCheckup))").font(.caption).foregroundStyle(.secondary)
            }
        } trailing: {
            SelectAllButton(allSelected: !fixable.isEmpty && fixable.isSubset(of: state.checkupInclude),
                            isEmpty: fixable.isEmpty || state.isCheckingUp || state.isRunningCheckup) { on in
                if on { state.checkupInclude.formUnion(fixable) } else { state.checkupInclude.subtract(fixable) }
            }
            GhostButton(title: "Scan Again", icon: "arrow.clockwise") { Task { await state.runCheckupScan() } }
                .disabled(state.isCheckingUp || state.isRunningCheckup)
            PillButton(title: state.isRunningCheckup ? "Running…" : "Run", icon: "play.fill") {
                if !state.checkupInclude.isEmpty && !state.isCheckingUp && !state.isRunningCheckup { confirm = true }
            }
            .opacity(state.checkupInclude.isEmpty || state.isCheckingUp ? 0.5 : 1)
        }
    }
}
