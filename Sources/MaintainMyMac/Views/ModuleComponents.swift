import SwiftUI
import AppKit

// MARK: - Intro screen shown before a module's first scan

struct ModuleIntro: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    var points: [(String, String)] = []     // (sf symbol, text)
    var buttonTitle = "Scan"
    var footnote: String? = nil
    let action: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 10)
            GroupIcon(icon: icon, tint: tint, size: 56)
            VStack(spacing: 10) {
                Headline(text: title, size: 30, alignment: .center)
                Text(message).font(.system(size: 14)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            if !points.isEmpty {
                // Numbered list in a hairline panel.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(points.indices, id: \.self) { i in
                        HStack(spacing: 12) {
                            IconBox(icon: points[i].0, tint: tint, size: 26)
                            Text(points[i].1).font(.system(size: 13))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(format: "%02d", i + 1))
                                .font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        if i < points.count - 1 { Divider().overlay(Theme.line) }
                    }
                }
                .frame(maxWidth: 520)
                .modifier(Panel())
            }
            BigRoundButton(title: buttonTitle, tint: tint, action: action)
            if let footnote {
                Text(footnote).font(.caption).foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// The main call to action of an intro screen: a large native button.
struct BigRoundButton: View {
    let title: String
    var tint: Color = Theme.accent
    var size: CGFloat = 96
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                Text(title)
            }
            .fixedSize()
        }
        .buttonStyle(CraftButtonStyle(kind: .primary(nil), hero: true))
    }
}

// MARK: - Scanning state

struct ScanningView: View {
    let tint: Color
    let title: String
    let status: String

    var body: some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large).tint(tint)
            VStack(spacing: 8) {
                Headline(text: title, size: 22, alignment: .center)
                Text(status.isEmpty ? "Working…" : status)
                    .font(Theme.mono(11.5)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 440)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Bottom action bar

struct ModuleBottomBar<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.canvas)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

// MARK: - Tri-state checkbox

struct TriCheck: View {
    enum Value { case on, off, mixed }
    let value: Value
    var tint: Color = Theme.accent
    let toggle: () -> Void
    var body: some View {
        NativeCheckbox(value: value == .on ? .on : value == .mixed ? .mixed : .off, action: toggle)
    }
}

/// Small square tag in monospaced capitals, like "EARLY ALPHA".
struct Chip: View {
    let text: String
    var tint: Color = .secondary
    var body: some View {
        Text(text.uppercased()).font(Theme.mono(9.5, weight: .semibold)).tracking(0.6)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(Rectangle().fill(tint.opacity(0.15)))
    }
}

/// Icon tile for group rows: the real app icon when there is one, otherwise a tinted symbol.
struct GroupIcon: View {
    let icon: String
    let tint: Color
    var appPath: String? = nil
    var size: CGFloat = 32
    var body: some View {
        if let appPath {
            FileIcon(path: appPath, size: size)
        } else {
            Image(systemName: icon)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Theme.tintGradient(Theme.tileColor(tint))))
        }
    }
}

// MARK: - Generic two-pane cleaning module (Cleanup, Privacy, Leftovers)

struct CleanModuleView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: CleanModuleStore

    let icon: String
    let tint: Color
    let title: String
    let message: String
    var points: [(String, String)] = []
    var cleanVerb = "Clean"
    var scanningTitle = "Scanning…"
    var footnote: String? = nil
    var showsSizes = true
    /// Shown above the results: rules that decide what the scan offers (Privacy's cookie rules).
    var rulesBar: AnyView? = nil

    @State private var confirm = false

    var body: some View {
        Group {
            if store.isScanning {
                ScanningView(tint: tint, title: scanningTitle, status: store.status)
            } else if !store.scanned {
                ModuleIntro(icon: icon, tint: tint, title: title, message: message, points: points,
                            footnote: footnote) { Task { await store.scan() } }
            } else if store.itemCount == 0 && !store.groups.contains(where: { $0.unavailableReason != nil }) {
                VStack(spacing: 0) {
                    AllClearView(tint: tint, title: "Nothing to clean", message: "Everything here is already tidy.")
                    ModuleBottomBar { scannedLabel } trailing: { GhostButton(title: "Scan Again", icon: "arrow.clockwise") { Task { await store.scan() } } }
                }
            } else {
                results
            }
        }
        .confirmationDialog("\(cleanVerb) \(store.selectedCount) item\(store.selectedCount == 1 ? "" : "s")\(showsSizes ? " (\(Format.bytes(store.selectedSize)))" : "")?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button(cleanVerb, role: .destructive) { clean() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
    }

    private var confirmMessage: String {
        let rows = store.groups.flatMap(\.items).contains {
            guard $0.selected, case .browserRows = $0.action else { return false }
            return true
        }
        if rows {
            return "Old cookies and history are removed from the browser's own files. A copy of each file goes to the Trash first, and anything else selected is removed as listed."
        }
        let trashes = store.groups.flatMap(\.items).contains { $0.selected && $0.action == .trash }
        let deletes = store.groups.flatMap(\.items).contains { $0.selected && $0.action == .delete }
        switch (deletes, trashes) {
        case (true, true): return "Caches and logs are removed permanently; everything else goes to the Trash."
        case (false, true): return "Selected items will be moved to the Trash."
        default: return "Selected items are removed permanently. Apps recreate what they need."
        }
    }

    private var scannedLabel: some View {
        Text("Scanned \(Format.relativeDate(store.lastScan))").font(.caption).foregroundStyle(.secondary)
    }

    private var results: some View {
        VStack(spacing: 0) {
            if let rulesBar {
                rulesBar
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            HStack(spacing: 0) {
                groupList.frame(width: 290)
                Rectangle().fill(Theme.line).frame(width: 1)
                detail.frame(maxWidth: .infinity)
            }
            ModuleBottomBar {
                VStack(alignment: .leading, spacing: 2) {
                    Text(showsSizes ? "\(Format.bytes(store.selectedSize)) selected" : "\(store.selectedCount) selected")
                        .font(.system(size: 15, weight: .semibold)).contentTransition(.numericText())
                    Text(showsSizes ? "of \(Format.bytes(store.totalSize)) found · \(store.status.isEmpty ? "scanned \(Format.relativeDate(store.lastScan))" : store.status)"
                                    : store.status.isEmpty ? "\(store.itemCount) found" : store.status)
                        .font(.caption).foregroundStyle(.secondary)
                }
            } trailing: {
                SelectAllButton(allSelected: store.allSelected, isEmpty: store.itemCount == 0) { store.setAll($0) }
                GhostButton(title: "Rescan", icon: "arrow.clockwise") { Task { await store.scan() } }
                PillButton(title: store.isCleaning ? "Working…" : cleanVerb, icon: "sparkles", tint: tint) {
                    if !store.isCleaning && store.selectedCount > 0 { confirm = true }
                }
                .opacity(store.selectedCount == 0 ? 0.5 : 1)
            }
        }
    }

    private var groupList: some View {
        VStack(spacing: 0) {
            SelectAllHeader(selected: store.selectedCount, total: store.itemCount) { store.setAll($0) }
        ScrollView {
            VStack(spacing: 4) {
                ForEach(store.groups) { g in
                    let sel = (store.focusedGroup?.id == g.id)
                    Button { store.focusedGroupID = g.id } label: {
                        HStack(spacing: 10) {
                            TriCheck(value: g.items.isEmpty || g.noneSelected ? .off : (g.allSelected ? .on : .mixed), tint: tint) {
                                store.setGroup(g, selected: !g.allSelected)
                            }
                            .disabled(g.items.isEmpty)
                            GroupIcon(icon: g.icon, tint: g.tint, appPath: g.appPath, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(g.unavailableReason != nil ? (g.unavailableCaption ?? "Needs access") : "\(g.items.count) item\(g.items.count == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(g.unavailableReason != nil ? Theme.cachesColor : .secondary)
                            }
                            Spacer(minLength: 4)
                            if showsSizes {
                                Text(Format.bytes(g.selectedSize > 0 ? g.selectedSize : g.totalSize))
                                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(g.selectedSize > 0 ? Theme.ink : Theme.faint)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Rectangle().fill(sel ? tint.opacity(0.16) : .clear))
                        .overlay(alignment: .leading) { Rectangle().fill(sel ? tint : .clear).frame(width: 2) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plainHand)
                }
            }
            .padding(10)
        }
        }
    }

    @ViewBuilder private var detail: some View {
        if let g = store.focusedGroup {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    GroupIcon(icon: g.icon, tint: g.tint, appPath: g.appPath, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(g.title).font(Theme.display(17))
                        Text(g.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    if g.isBlocked, let name = g.blockingAppName {
                        PillButton(title: "Quit \(name)", icon: "xmark.circle", tint: Theme.cachesColor) {
                            for id in g.blockingBundleIDs {
                                NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { store.objectWillChange.send() }
                        }
                    }
                }
                .padding(18)
                if g.isBlocked, let name = g.blockingAppName {
                    Label("\(name) is open. Quit it to clean this group — it will be skipped otherwise.", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(Theme.cachesColor).padding(.horizontal, 18).padding(.bottom, 8)
                }
                Rectangle().fill(Theme.line).frame(height: 1)
                if let reason = g.unavailableReason, g.items.isEmpty {
                    NeedsAccessView(reason: reason, link: g.unavailableAction)
                } else if g.items.isEmpty {
                    EmptyHint(systemImage: "checkmark.circle", title: "Nothing here")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(g.items) { item in
                                HoverRow {
                                    CleanItemRow(item: item, tint: tint, showsSize: showsSizes) { store.toggle(item: item, in: g) }
                                }
                            }
                        }
                        .padding(10)
                    }
                }
            }
        }
    }

    private func clean() {
        Task {
            let r = await store.clean()
            var msg = r.freed > 0 ? "\(cleanVerb == "Clean" ? "Cleaned" : "Removed") \(Format.bytes(r.freed))" : "Done — \(r.done) item\(r.done == 1 ? "" : "s")"
            if !r.skippedGroups.isEmpty { msg += " · skipped \(r.skippedGroups.joined(separator: ", ")) (open)" }
            if r.failed > 0 { msg += " · \(r.failed) couldn't be removed" }
            state.notify(msg, r.failed > 0 || !r.skippedGroups.isEmpty ? .warning : .success)
            state.refreshVolume()
        }
    }
}

struct CleanItemRow: View {
    let item: CleanItem
    let tint: Color
    var showsSize = true
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            DSCheck(isOn: item.selected, tint: tint, toggle: toggle)
            if let url = item.revealURL, FileOps.exists(url) {
                FileIcon(path: url.path, size: 26)
            } else {
                Image(systemName: "gearshape").frame(width: 26, height: 26).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if let caution = item.caution { Chip(text: caution, tint: Theme.cachesColor) }
                }
                if let d = item.detail {
                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if showsSize, item.size > 0 {
                Text(Format.bytes(item.size)).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if let url = item.revealURL {
                IconButton(icon: "magnifyingglass", help: "Show in Finder") { FileOps.reveal(url) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .handCursor()
    }
}

struct NeedsAccessView: View {
    @EnvironmentObject var permissions: PermissionsManager
    let reason: String
    var link: CleanGroup.SettingsLink? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.system(size: 36)).foregroundStyle(Theme.cachesColor)
            Text(reason).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            PillButton(title: link?.title ?? "Open Full Disk Access", icon: "gearshape", tint: Theme.cachesColor) {
                if let link { NSWorkspace.shared.open(link.url) } else { permissions.openFullDiskAccessSettings() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}

struct AllClearView: View {
    let tint: Color
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 14) {
            IconBox(icon: "checkmark", tint: Theme.pressureGreen, size: 84)
            Headline(text: title, size: 24, alignment: .center)
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
