import SwiftUI
import AppKit

struct AppManagerView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""
    @State private var hideSystem = true
    @State private var sort: SortKey = .size
    @State private var uninstallTarget: InstalledApp?
    @State private var section: Section = .installed
    @State private var unusedOnly = false

    enum Section: Hashable { case installed, leftovers }

    enum SortKey: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name", lastUsed = "Last Used"
        var id: String { rawValue }
    }

    private var filtered: [InstalledApp] {
        var apps = state.apps
        if hideSystem { apps = apps.filter { !$0.isSystem } }
        if unusedOnly {
            let cutoff = Date().addingTimeInterval(-90 * 86_400)
            apps = apps.filter { ($0.lastUsed ?? .distantPast) < cutoff }
        }
        if !query.isEmpty { apps = apps.filter { $0.name.localizedCaseInsensitiveContains(query) } }
        switch sort {
        case .size: apps.sort { $0.sizeBytes > $1.sizeBytes }
        case .name: apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .lastUsed: apps.sort { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        }
        return apps
    }
    private var totalSize: Int64 { filtered.reduce(0) { $0 + $1.sizeBytes } }
    private var largest: Int64 { filtered.map(\.sizeBytes).max() ?? 1 }

    var body: some View {
        VStack(spacing: 0) {
            Segmented(items: [
                .init(value: .installed, title: "Installed Apps", icon: "square.grid.2x2"),
                .init(value: .leftovers, title: "Leftovers", icon: "puzzlepiece.extension")
            ], selection: $section)
            .padding(.vertical, 12)
            Rectangle().fill(Theme.line).frame(height: 1)
            if section == .installed { installed } else { LeftoversPane() }
        }
    }

    private var installed: some View {
        VStack(spacing: 0) {
            controls
            Rectangle().fill(Theme.line).frame(height: 1)
            if state.isScanningApps && state.apps.isEmpty {
                ProgressView("Scanning applications…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                EmptyHint(systemImage: "app.dashed", title: "No applications found",
                          subtitle: "Run a scan to list installed apps and their sizes.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { app in
                            HoverRow {
                                AppRow(app: app, fraction: largest > 0 ? Double(app.sizeBytes) / Double(largest) : 0) {
                                    uninstallTarget = app
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
            }
        }
        .sheet(item: $uninstallTarget) { app in UninstallSheet(app: app) }
        .onAppear { if state.apps.isEmpty { state.scanApps() } }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search apps", text: $query).textFieldStyle(.plain).frame(width: 180)
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Rectangle().fill(Color.primary.opacity(0.045)))
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))

            Menu {
                ForEach(SortKey.allCases) { key in
                    Button { sort = key } label: {
                        Label(key.rawValue, systemImage: sort == key ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 5) { Image(systemName: "arrow.up.arrow.down"); Text(sort.rawValue) }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Rectangle().fill(Color.primary.opacity(0.045)))
            }
            .menuStyle(.borderlessButton).fixedSize()

            HStack(spacing: 7) {
                Text("Hide system").font(.system(size: 12.5)).foregroundStyle(.secondary)
                DSToggle(isOn: $hideSystem)
            }
            HStack(spacing: 7) {
                Text("Unused 3+ months").font(.system(size: 12.5)).foregroundStyle(.secondary)
                DSToggle(isOn: $unusedOnly, tint: Theme.cachesColor)
            }
            Spacer()
            Text("\(filtered.count) apps · \(Format.bytes(totalSize))").font(.subheadline).foregroundStyle(.secondary)
            IconButton(icon: "arrow.clockwise", help: "Rescan applications") { state.scanApps() }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(VisualEffect(material: .underWindowBackground))
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let fraction: Double
    let onUninstall: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            FileIcon(path: app.path.path, size: 38)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.name).fontWeight(.medium)
                    if app.isSystem {
                        Text("System").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.secondary.opacity(0.18), in: Rectangle()).foregroundStyle(.secondary)
                    }
                }
                MeterBar(fraction: fraction, tint: app.isSystem ? Theme.systemColor : Theme.mediaColor, height: 5)
                    .frame(maxWidth: 320)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.bytes(app.sizeBytes)).fontWeight(.semibold).monospacedDigit()
                Text("Used \(Format.relativeDate(app.lastUsed))").font(.caption).foregroundStyle(.secondary)
            }
            Button(action: onUninstall) {
                Image(systemName: "trash").foregroundStyle(app.isSystem ? .secondary : Theme.pressureRed)
                    .frame(width: 30, height: 30)
                    .background(Rectangle().fill(Color.primary.opacity(0.045)))
            }
            .buttonStyle(.plainHand)
            .disabled(app.isSystem)
            .help(app.isSystem ? "System apps can't be removed" : "Uninstall \(app.name)")
        }
    }
}

/// Uninstall one app and pick its leftovers. Also opened from Storage Map.
struct UninstallSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let app: InstalledApp

    @State private var leftovers: [UserFile] = []
    @State private var selected: Set<String> = []
    @State private var loading = true
    @State private var problem: Problem?
    @State private var fixing = false

    /// What went wrong last; an uninstall failure carries the fix the sheet offers for it.
    private enum Problem: Equatable {
        case uninstall(UninstallError)
        case note(String)
    }

    private var selectedLeftovers: [UserFile] { leftovers.filter { selected.contains($0.id) } }
    private var totalToRemove: Int64 { app.sizeBytes + selectedLeftovers.reduce(0) { $0 + $1.sizeBytes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                FileIcon(path: app.path.path, size: 48)
                VStack(alignment: .leading) {
                    Text("Uninstall \(app.name)").font(Theme.display(18))
                    Text(Format.bytes(app.sizeBytes) + " app bundle").foregroundStyle(.secondary)
                }
            }

            if loading {
                ProgressView("Finding associated files…").frame(maxWidth: .infinity).padding()
            } else if leftovers.isEmpty {
                Text("No leftover support files found.").foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Associated files").font(.headline)
                    Spacer()
                    SelectAllButton(allSelected: selected.count == leftovers.count) { on in
                        selected = on ? Set(leftovers.map(\.id)) : []
                    }
                    .controlSize(.small)
                }
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(leftovers) { file in
                            HoverRow {
                                HStack(spacing: 10) {
                                    DSCheck(isOn: selected.contains(file.id)) {
                                        if selected.contains(file.id) { selected.remove(file.id) } else { selected.insert(file.id) }
                                    }
                                    VStack(alignment: .leading) {
                                        Text(file.name).lineLimit(1)
                                        Text(file.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(Format.bytes(file.sizeBytes)).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .frame(height: 200)
            }

            if let problem {
                problemCallout(problem)
            }

            HStack {
                Text("Will move \(Format.bytes(totalToRemove)) to Trash").foregroundStyle(.secondary)
                Spacer()
                GhostButton(title: "Cancel") { dismiss() }
                GhostButton(title: "Reset App", icon: "arrow.counterclockwise") { performReset() }
                    .disabled(selectedLeftovers.isEmpty)
                    .help("Remove the selected settings and data but keep the app — like a fresh install")
                PillButton(title: "Uninstall", icon: "trash", tint: Theme.pressureRed) { performUninstall() }
                    .disabled(fixing)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(AppBackground())
        .onAppear {
            Task.detached {
                let found = AppManager.leftovers(for: app)
                await MainActor.run {
                    leftovers = found
                    selected = Set(found.map { $0.id })
                    loading = false
                }
            }
        }
    }

    // MARK: Problems and their fixes

    /// The whole message (wrapped, never cut off) plus the button that fixes it, when there is one.
    private func problemCallout(_ problem: Problem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.pressureRed)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 10) {
                Text(message(problem))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                fixButtons(problem)
            }
        }
        .padding(12)
        .background(Rectangle().fill(Theme.pressureRed.opacity(0.12)))
        .overlay(Rectangle().strokeBorder(Theme.pressureRed.opacity(0.35), lineWidth: 1))
    }

    private func message(_ problem: Problem) -> String {
        switch problem {
        case .uninstall(let e): return e.errorDescription ?? "\(app.name) couldn't be moved to the Trash."
        case .note(let text): return text
        }
    }

    @ViewBuilder private func fixButtons(_ problem: Problem) -> some View {
        switch problem {
        case .uninstall(.needsPassword):
            HStack(spacing: 8) {
                PillButton(title: fixing ? "Waiting for your password…" : "Uninstall with Password",
                           icon: "lock.open.fill", tint: Theme.pressureRed) { fixWithPassword() }
                    .disabled(fixing)
                if fixing { ProgressView().controlSize(.small) }
            }
        case .uninstall(.needsAppManagement):
            HStack(spacing: 8) {
                PillButton(title: "Open App Management", icon: "gearshape.fill") { openAppManagementSettings() }
                GhostButton(title: "Try Again", icon: "arrow.clockwise") { performUninstall() }
            }
        case .uninstall(.failed):
            GhostButton(title: "Show in Finder", icon: "magnifyingglass") { FileOps.reveal(app.path) }
                .help("Drag it to the Trash from Finder instead")
        case .note:
            EmptyView()
        }
    }

    /// One administrator prompt makes the app the user's own, then the normal uninstall runs again.
    private func fixWithPassword() {
        fixing = true
        let target = app
        Task.detached(priority: .userInitiated) {
            let result = AppManager.takeOwnership(of: target)
            await MainActor.run {
                fixing = false
                switch result {
                case .done: performUninstall()
                case .cancelled: break   // keep the message so they can try again
                case .blocked: problem = .uninstall(.needsAppManagement(app: target.name))
                case .failed(let detail): problem = .uninstall(.failed(detail))
                }
            }
        }
    }

    private func openAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func performReset() {
        if NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID ?? "-").isEmpty == false {
            problem = .note("Quit \(app.name) first, then reset it.")
            return
        }
        let freed = UserFilesScanner.moveToTrash(selectedLeftovers)
        state.notify("Reset \(app.name) — moved \(Format.bytes(freed)) of its data to the Trash", .success)
        dismiss()
    }

    private func performUninstall() {
        let total = totalToRemove
        do {
            try state.uninstall(app, leftovers: selectedLeftovers)
            state.notify("Moved \(app.name) (\(Format.bytes(total))) to Trash", .success)
            dismiss()
        } catch let e as UninstallError {
            problem = .uninstall(e)
        } catch {
            problem = .uninstall(.failed(error.localizedDescription))
        }
    }
}

/// Support files of apps that were deleted without an uninstaller.
private struct LeftoversPane: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        CleanModuleView(
            store: state.leftovers, icon: "puzzlepiece.extension.fill", tint: Theme.mediaColor,
            title: "App Leftovers",
            message: "Dragging an app to the Trash leaves its settings, caches and support files behind. Find the ones whose app is gone.",
            points: [("checkmark.shield", "Only items whose developer has no app left on this Mac are listed"),
                     ("trash", "Everything goes to the Trash, so it can be restored")],
            cleanVerb: "Remove",
            scanningTitle: "Looking for leftovers…")
    }
}
