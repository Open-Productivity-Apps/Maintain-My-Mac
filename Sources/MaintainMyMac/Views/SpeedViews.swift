import SwiftUI
import AppKit

// MARK: - Maintenance

struct MaintenanceView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: MaintenanceStore
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                list.frame(width: 350)
                Rectangle().fill(Theme.line).frame(width: 1)
                detail.frame(maxWidth: .infinity)
            }
            ModuleBottomBar {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(store.selectedCount) task\(store.selectedCount == 1 ? "" : "s") selected").font(.system(size: 15, weight: .semibold))
                    (Text("\(store.dueCount) due · tasks marked ") + Text(Image(systemName: "lock.fill")) + Text(" ask for your password once"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } trailing: {
                SelectAllButton(allSelected: store.allSelected, isEmpty: store.tasks.isEmpty) { store.setAll($0) }
                GhostButton(title: "Select Due", icon: "checklist") { store.selectDue() }
                PillButton(title: store.isRunning ? "Running…" : "Run", icon: "play.fill", tint: Theme.developerColor) {
                    if store.selectedCount > 0 && !store.isRunning { confirm = true }
                }
                .opacity(store.selectedCount == 0 ? 0.5 : 1)
            }
        }
        .confirmationDialog("Run \(store.selectedCount) maintenance task\(store.selectedCount == 1 ? "" : "s")?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Run") { Task { let (m, k) = await store.runSelected(); state.notify(m, k) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(store.tasks.contains { $0.selected && $0.needsAdmin } ? "Some tasks need administrator rights — macOS will ask for your password once." : "These run as you; no password needed.")
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            SelectAllHeader(selected: store.selectedCount, total: store.tasks.count,
                            note: "\(store.selectedCount) of \(store.tasks.count) · \(store.dueCount) due") { store.setAll($0) }
        ScrollView {
            VStack(spacing: 4) {
                ForEach(store.tasks) { t in
                    let sel = store.focusedID == t.id
                    Button { store.focusedID = t.id } label: {
                        HStack(spacing: 11) {
                            DSCheck(isOn: t.selected, tint: Theme.developerColor) { store.toggle(t) }
                            GroupIcon(icon: t.icon, tint: t.tint, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(t.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if t.needsAdmin {
                                        // Red: asks for your password. Green and open: you gave it this session.
                                        Image(systemName: store.adminGranted ? "lock.open.fill" : "lock.fill")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(store.adminGranted ? Theme.pressureGreen : Theme.pressureRed)
                                            .help(store.adminGranted ? "Your password was given this session" : "Asks for your password")
                                    }
                                }
                                Text(statusText(t)).font(.caption).foregroundStyle(statusColor(t)).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            stateIcon(t)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Rectangle().fill(sel ? Theme.developerColor.opacity(0.16) : .clear))
                        .overlay(alignment: .leading) { Rectangle().fill(sel ? Theme.developerColor : .clear).frame(width: 2) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plainHand)
                }
            }
            .padding(10)
        }
        }
    }

    @ViewBuilder private func stateIcon(_ t: MaintenanceTask) -> some View {
        switch t.state {
        case .running, .queued: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.pressureGreen)
        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.pressureRed)
        case .idle: EmptyView()
        }
    }

    private func statusText(_ t: MaintenanceTask) -> String {
        switch t.state {
        case .queued: return "Waiting…"
        case .running: return "Running…"
        case .done: return "Done just now"
        case .failed(let why): return why
        case .idle:
            guard let last = store.lastRun(t) else { return t.routine ? "Never run" : "Fix — run when needed" }
            return (store.isDue(t) ? "Due · last run " : "Last run ") + Format.relativeDate(last)
        }
    }
    private func statusColor(_ t: MaintenanceTask) -> Color {
        if case .failed = t.state { return Theme.pressureRed }
        return t.routine && store.isDue(t) && t.state == .idle ? Theme.cachesColor : .secondary
    }

    @ViewBuilder private var detail: some View {
        if let t = store.focused {
            VStack(alignment: .leading, spacing: 16) {
                GroupIcon(icon: t.icon, tint: t.tint, size: 64)
                Text(t.title).font(Theme.display(24)).tracking(-0.4)
                Text(t.summary).font(.system(size: 15, weight: .medium))
                Text(t.details).foregroundStyle(.secondary).frame(maxWidth: 560, alignment: .leading)
                HStack(spacing: 8) {
                    Chip(text: t.needsAdmin ? "Needs your password" : "No password needed", tint: t.needsAdmin ? Theme.cachesColor : Theme.pressureGreen)
                    Chip(text: "Suggested every \(t.intervalDays) days")
                    if !t.requiresQuit.isEmpty { Chip(text: "Quit Mail first", tint: Theme.pressureYellow) }
                    if !t.routine { Chip(text: "Run when something's wrong", tint: Theme.accent2) }
                }
                Spacer()
                Card(padding: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "memorychip").foregroundStyle(Theme.pressureGreen)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Freeing up memory?").font(.system(size: 13, weight: .semibold))
                            Text("The Memory tab shows which apps are holding RAM and can quit them for you.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        GhostButton(title: "Open Memory") { state.selectedTab = .memory }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - Updater

struct UpdatesView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: UpdatesStore

    var body: some View {
        Group {
            if store.isChecking {
                ScanningView(tint: Theme.appsColor, title: "Checking for updates…", status: store.status)
            } else if store.lastCheck == nil {
                ModuleIntro(icon: "arrow.down.app.fill", tint: Theme.appsColor, title: "Updates",
                            message: "See which of your apps have newer versions — from the developer, the App Store or Homebrew.",
                            points: [("antenna.radiowaves.left.and.right", "Reads each app's own update feed, the way the app itself would"),
                                     ("bag", "Checks the Mac App Store for apps you got there"),
                                     ("mug", "Upgrades Homebrew apps in place")],
                            buttonTitle: "Check",
                            footnote: "Only app versions are sent to each app's update server or Apple. Nothing about you is.") {
                    Task { await store.check() }
                }
            } else if store.updates.isEmpty {
                VStack(spacing: 0) {
                    AllClearView(tint: Theme.appsColor, title: "Everything's up to date",
                                 message: "No newer versions were found for your apps.")
                    ModuleBottomBar {
                        Text("Checked \(Format.relativeDate(store.lastCheck))").font(.caption).foregroundStyle(.secondary)
                    } trailing: { GhostButton(title: "Check Again", icon: "arrow.clockwise") { Task { await store.check() } } }
                }
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(store.updates) { u in
                                HoverRow { UpdateRow(update: u) { store.toggle(u) } }
                            }
                        }
                        .padding(14)
                    }
                    ModuleBottomBar {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(store.updates.count) update\(store.updates.count == 1 ? "" : "s") available").font(.system(size: 15, weight: .semibold))
                            Text(store.status.isEmpty ? "Checked \(Format.relativeDate(store.lastCheck))" : store.status).font(.caption).foregroundStyle(.secondary)
                        }
                    } trailing: {
                        SelectAllButton(allSelected: store.selected.count == store.updates.count) { store.setAll($0) }
                        GhostButton(title: "Check Again", icon: "arrow.clockwise") { Task { await store.check() } }
                        PillButton(title: store.isUpdating ? "Updating…" : "Update \(store.selected.count)", icon: "arrow.down.circle", tint: Theme.appsColor) {
                            guard !store.isUpdating else { return }
                            Task { let (m, k) = await store.updateSelected(); state.notify(m, k) }
                        }
                        .opacity(store.selected.isEmpty ? 0.5 : 1)
                    }
                }
            }
        }
    }
}

private struct UpdateRow: View {
    let update: AppUpdate
    let toggle: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            DSCheck(isOn: update.selected, tint: Theme.appsColor, toggle: toggle)
            FileIcon(path: update.appPath, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(update.name).font(.system(size: 13.5, weight: .semibold))
                HStack(spacing: 6) {
                    Text(update.installed).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint)
                    Text(update.available).foregroundStyle(Theme.appsColor).fontWeight(.semibold)
                }
                .font(.system(size: 12)).monospacedDigit()
            }
            Spacer()
            Chip(text: update.source.label, tint: update.source.label == "Homebrew" ? Theme.cachesColor : Theme.appsColor)
            if case .sparkle(_, let notes?) = update.source {
                IconButton(icon: "doc.text", help: "Release notes") { NSWorkspace.shared.open(notes) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }
}
