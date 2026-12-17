import SwiftUI

struct LoginAppsView: View {
    @EnvironmentObject var state: AppState
    @State private var hideApple = true
    @State private var itemToRemove: LoginItem?
    @State private var confirmRemoveAll = false
    @State private var working = false

    /// What the bulk buttons act on: every non-Apple launch agent and daemon.
    private var bulk: [LoginItem] { LoginItemsManager.bulkEligible(state.loginItems) }

    private var items: [LoginItem] {
        hideApple ? state.loginItems.filter { !$0.isApple } : state.loginItems
    }
    private var grouped: [(LoginItemKind, [LoginItem])] {
        Dictionary(grouping: items, by: { $0.kind }).sorted { $0.key.rawValue < $1.key.rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card(padding: 14) {
                        HStack(spacing: 12) {
                            AppMark(size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Open Maintain My Mac at login").font(.system(size: 14, weight: .medium))
                                Text("Starts in the menu bar, with memory and junk alerts.").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            DSToggle(isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                        }
                    }

                    if state.loginItems.isEmpty {
                        EmptyHint(systemImage: "power", title: "No startup items found",
                                  subtitle: "Launch agents and daemons that start automatically will appear here.")
                    } else {
                        ForEach(grouped, id: \.0) { kind, list in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text(kind.rawValue.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(0.9)
                                        .foregroundStyle(.secondary)
                                    HoverInfo(icon: "info.circle") {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(kind.rawValue).font(.headline)
                                            Text(Self.explain(kind)).font(.callout).foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                                .padding(.leading, 4)
                                Card(padding: 6) {
                                    VStack(spacing: 2) {
                                        ForEach(list) { item in
                                            LoginRow(item: item,
                                                     onToggle: { newVal in toggle(item, newVal) },
                                                     onRemove: { itemToRemove = item })
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .onAppear { if state.loginItems.isEmpty { state.refreshLoginItems() } }
        .confirmationDialog("Remove all \(bulk.count) startup items?", isPresented: $confirmRemoveAll, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) { removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their launch files go to the Trash, so you can restore them. Apple's own items are never touched. Items installed for all users ask for your password once.")
        }
        .confirmationDialog("Remove \(itemToRemove?.label ?? "")?",
                            isPresented: Binding(get: { itemToRemove != nil }, set: { if !$0 { itemToRemove = nil } }),
                            titleVisibility: .visible) {
            Button("Remove from startup", role: .destructive) {
                if let item = itemToRemove { remove(item) }
                itemToRemove = nil
            }
            Button("Cancel", role: .cancel) { itemToRemove = nil }
        } message: {
            Text("Its launch agent is moved to the Trash, so it won't start at login. You can restore it from the Trash.")
        }
    }

    private var controls: some View {
        HStack {
            Text("\(items.count) startup items").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            GhostButton(title: "Disable All", icon: "pause.circle") { setAll(false) }
                .disabled(working || !bulk.contains { $0.enabled })
                .help("Turn off every startup item except Apple's")
            GhostButton(title: "Enable All", icon: "play.circle") { setAll(true) }
                .disabled(working || !bulk.contains { !$0.enabled })
            GhostButton(title: "Remove All", icon: "trash", role: .destructive) { confirmRemoveAll = true }
                .disabled(working || bulk.isEmpty)
            Divider().frame(height: 18)
            HStack(spacing: 7) {
                Text("Hide Apple").font(.system(size: 12.5)).foregroundStyle(.secondary)
                DSToggle(isOn: $hideApple)
            }
            IconButton(icon: "arrow.clockwise", help: "Rescan startup items") { state.refreshLoginItems() }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.canvas)   // the app's own background, not macOS's grey bar
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func setAll(_ enabled: Bool) {
        working = true
        let items = state.loginItems
        Task {
            let r = await Task.detached { LoginItemsManager.setEnabled(enabled, items: items) }.value
            working = false
            state.refreshLoginItems()
            if let e = r.error { state.notify(e, .warning) }
            else { state.notify("\(enabled ? "Turned on" : "Turned off") \(r.changed) startup item\(r.changed == 1 ? "" : "s")", .success) }
        }
    }

    private func removeAll() {
        working = true
        let items = state.loginItems
        Task {
            let r = await Task.detached { LoginItemsManager.remove(items) }.value
            working = false
            state.refreshLoginItems()
            if let e = r.error { state.notify(e, .warning) }
            else { state.notify("Moved \(r.removed) startup item\(r.removed == 1 ? "" : "s") to the Trash", .success) }
        }
    }

    private func toggle(_ item: LoginItem, _ enabled: Bool) {
        guard item.scope != "User" else {
            do { try state.toggleLoginItem(item, enabled: enabled) }
            catch { state.notify(error.localizedDescription, .error) }
            return
        }
        Task {   // installed for all users: one administrator prompt
            let r = await Task.detached { LoginItemsManager.setEnabled(enabled, items: [item]) }.value
            state.refreshLoginItems()
            if let e = r.error { state.notify(e, .warning) }
        }
    }
    private func remove(_ item: LoginItem) {
        guard item.scope != "User" else {
            do { try state.removeLoginItem(item); state.notify("Removed \(item.label) from startup", .success) }
            catch { state.notify(error.localizedDescription, .error) }
            return
        }
        Task {
            let r = await Task.detached { LoginItemsManager.remove([item]) }.value
            state.refreshLoginItems()
            if let e = r.error { state.notify(e, .warning) } else { state.notify("Moved \(item.label) to the Trash", .success) }
        }
    }
}

extension LoginAppsView {
    /// What each kind of startup item is, in plain words.
    static func explain(_ kind: LoginItemKind) -> String {
        switch kind {
        case .loginItem:
            return "An app or helper that opens when you log in, as listed in System Settings › General › Login Items."
        case .launchAgent:
            return "A small background helper an app installs. macOS starts it when you log in and it runs as you: updaters, sync clients and menu bar helpers are usually agents. Turning one off stops it starting until you turn it back on."
        case .launchDaemon:
            return "A background service macOS starts when the Mac starts up, before anyone logs in, with full system rights. Backup tools, VPNs and drivers use daemons. Changing one asks for your password, and some apps stop working properly without theirs."
        }
    }
}

private struct LoginRow: View {
    let item: LoginItem
    let onToggle: (Bool) -> Void
    let onRemove: () -> Void

    /// Apple's own items stay read-only; everything else can be switched or removed.
    private var editable: Bool { !LoginItemsManager.bulkEligible([item]).isEmpty }

    private var iconPath: String? {
        if let owner = item.ownerPath { return owner }
        guard let p = item.program else { return nil }
        if let range = p.range(of: ".app/") { return String(p[..<range.lowerBound]) + ".app" }
        return p
    }

    var body: some View {
        HoverRow {
            HStack(spacing: 12) {
                if let iconPath { FileIcon(path: iconPath, size: 28) }
                else { Image(systemName: "terminal").frame(width: 28, height: 28).foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    // The app first, so it's clear what is starting; then its technical name.
                    if let owner = item.ownerName {
                        Text(owner).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text(item.label).font(item.ownerName == nil ? .system(size: 13, weight: .medium) : Theme.mono(11))
                            .foregroundStyle(item.ownerName == nil ? .primary : .secondary).lineLimit(1)
                        if item.isApple {
                            Text("Apple").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.secondary.opacity(0.18), in: Rectangle()).foregroundStyle(.secondary)
                        }
                        Text(item.scope).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.secondary.opacity(0.14), in: Rectangle()).foregroundStyle(.secondary)
                    }
                    if let program = item.program {
                        Text(program).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                DSToggle(isOn: Binding(get: { item.enabled }, set: onToggle), enabled: editable)
                    .help(item.scope == "User" || !editable ? "" : "Asks for your password: installed for all users")
                Button(action: onRemove) {
                    Image(systemName: "trash").foregroundStyle(editable ? Theme.pressureRed : .secondary)
                        .frame(width: 28, height: 28).background(Rectangle().fill(Color.primary.opacity(0.045)))
                }
                .buttonStyle(.plainHand)
                .disabled(!editable)
                .help(!editable ? (item.isApple ? "Part of macOS: left alone" : "Manage in System Settings › General › Login Items")
                      : item.scope == "User" ? "Remove from startup" : "Remove from startup (asks for your password)")
            }
        }
    }
}
