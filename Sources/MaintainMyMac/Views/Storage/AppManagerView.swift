import SwiftUI
import AppKit

struct AppManagerView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""
    @State private var hideSystem = true
    @State private var sort: SortKey = .size
    @State private var descending = true
    @State private var uninstallTarget: InstalledApp?
    @State private var section: Section = .installed
    @State private var unusedOnly = false
    @State private var companies: Set<String> = []
    @State private var showFilter = false
    @FocusState private var searchFocused: Bool

    enum Section: Hashable { case installed, leftovers }

    enum SortKey: String, CaseIterable, Identifiable {
        case lastUsed = "Last used", name = "Name", size = "Size"
        var id: String { rawValue }
        func label(descending: Bool) -> String {
            switch self {
            case .lastUsed: return descending ? "Last used · recent first" : "Last used · oldest first"
            case .name: return descending ? "Name · Z to A" : "Name · A to Z"
            case .size: return descending ? "Size · largest first" : "Size · smallest first"
            }
        }
    }

    /// The developer behind an app, from its bundle id: com.microsoft.Word → Microsoft.
    static func company(of app: InstalledApp) -> String? {
        guard let id = app.bundleID?.lowercased() else { return nil }
        let parts = id.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        let key = String(parts[1])
        let known = ["microsoft": "Microsoft", "adobe": "Adobe", "google": "Google", "apple": "Apple",
                     "jetbrains": "JetBrains", "mozilla": "Mozilla", "blackmagic-design": "Blackmagic Design",
                     "tinyspeck": "Slack", "spotify": "Spotify", "docker": "Docker", "zoom": "Zoom",
                     "electron": "Electron apps", "github": "GitHub", "openai": "OpenAI", "anthropic": "Anthropic",
                     "readdle": "Readdle", "cleverfiles": "CleverFiles", "goodnotesapp": "Goodnotes",
                     "bytedance": "ByteDance", "tableausoftware": "Tableau", "rstudio": "Posit (RStudio)",
                     "bluestacks": "BlueStacks", "wondershare": "Wondershare", "utmapp": "UTM", "todesktop": "ToDesktop"]
        return known[key] ?? key.prefix(1).uppercased() + key.dropFirst()
    }

    private var visibleApps: [InstalledApp] {
        var apps = state.apps
        if hideSystem { apps = apps.filter { !$0.isSystem } }
        if unusedOnly {
            let cutoff = Date().addingTimeInterval(-90 * 86_400)
            apps = apps.filter { ($0.lastUsed ?? .distantPast) < cutoff }
        }
        return apps
    }

    /// Companies with more than one app come first; each shows how many apps it has here.
    private var companyCounts: [(name: String, count: Int)] {
        Dictionary(grouping: visibleApps.compactMap(Self.company), by: { $0 })
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    private var filtered: [InstalledApp] {
        var apps = visibleApps
        if !companies.isEmpty { apps = apps.filter { Self.company(of: $0).map(companies.contains) ?? false } }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            apps = apps.filter { $0.name.localizedCaseInsensitiveContains(q) || (Self.company(of: $0)?.localizedCaseInsensitiveContains(q) ?? false) }
        }
        switch sort {
        case .size: apps.sort { descending ? $0.sizeBytes > $1.sizeBytes : $0.sizeBytes < $1.sizeBytes }
        case .name: apps.sort { ($0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending) != descending }
        case .lastUsed: apps.sort { descending ? ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast)
                                               : ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
        return apps
    }
    private var totalSize: Int64 { filtered.reduce(0) { $0 + $1.sizeBytes } }
    private var largest: Int64 { filtered.map(\.sizeBytes).max() ?? 1 }
    private var activeFilters: Int { (hideSystem ? 1 : 0) + (unusedOnly ? 1 : 0) + companies.count + (section == .leftovers ? 1 : 0) }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Rectangle().fill(Theme.line).frame(height: 1)
            if section == .installed { installed } else { LeftoversPane() }
        }
        .onAppear { if state.apps.isEmpty { state.scanApps() } }
    }

    // MARK: Search, filter, sort

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    TextField(section == .installed ? "Search apps or companies" : "Search is for installed apps", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 15))
                        .focused($searchFocused)
                        .disabled(section != .installed)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                            .buttonStyle(.plainHand).help("Clear the search")
                    }
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(Theme.raised)
                .overlay(Rectangle().strokeBorder(searchFocused ? Theme.fill : Theme.lineStrong, lineWidth: 1))
                Button { searchFocused = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .buttonStyle(CraftButtonStyle(kind: .primary(nil)))
                    .controlSize(.extraLarge)
                    .disabled(section != .installed)

                Button { showFilter.toggle() } label: {
                    Label(activeFilters > 0 ? "Filter · \(activeFilters)" : "Filter", systemImage: "line.3.horizontal.decrease")
                }
                .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                .controlSize(.extraLarge)
                .popover(isPresented: $showFilter, arrowEdge: .bottom) { filterPanel }

                Menu {
                    ForEach(SortKey.allCases) { key in
                        ForEach([true, false], id: \.self) { desc in
                            Button { sort = key; descending = desc } label: {
                                if sort == key && descending == desc { Label(key.label(descending: desc), systemImage: "checkmark") }
                                else { Text(key.label(descending: desc)) }
                            }
                        }
                        if key != SortKey.allCases.last { Divider() }
                    }
                } label: {
                    Label(sort.rawValue, systemImage: descending ? "arrow.down" : "arrow.up")
                        .font(Theme.mono(12.5, weight: .semibold)).tracking(1.2).textCase(.uppercase)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                // The border goes on the menu itself: menus ignore styling inside their label.
                .padding(.horizontal, 18).frame(height: 42)
                .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
                .disabled(section != .installed)
                .handCursor()
                .help("Sort")
            }
            HStack(spacing: 8) {
                Text(section == .installed ? "\(filtered.count) apps · \(Format.bytes(totalSize))" : "Leftovers of apps that were deleted")
                    .font(Theme.mono(10.5, weight: .medium)).tracking(0.8).foregroundStyle(.secondary)
                ForEach(Array(companies).sorted(), id: \.self) { name in
                    Button { companies.remove(name) } label: {
                        HStack(spacing: 4) { Text(name.uppercased()); Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                            .font(Theme.mono(10, weight: .semibold)).tracking(0.6)
                            .foregroundStyle(Theme.onFill).padding(.horizontal, 7).frame(height: 20)
                            .background(Theme.fill)
                    }
                    .buttonStyle(.plainHand).help("Remove this filter")
                }
                Spacer()
                IconButton(icon: "arrow.clockwise", help: "Rescan applications") { state.scanApps() }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var filterPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SHOW").font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
            Segmented(items: [
                .init(value: .installed, title: "Installed Apps", icon: "square.grid.2x2"),
                .init(value: .leftovers, title: "Leftovers", icon: "puzzlepiece.extension")
            ], selection: $section)
            Toggle("Hide system apps", isOn: $hideSystem).toggleStyle(.checkbox)
            Toggle("Not used for 3 months or more", isOn: $unusedOnly).toggleStyle(.checkbox)
            HStack {
                Text("COMPANIES").font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
                Spacer()
                if !companies.isEmpty { Button("Clear") { companies = [] }.buttonStyle(.plainHand).font(.caption) }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(companyCounts, id: \.name) { company in
                        let on = companies.contains(company.name)
                        Button {
                            if on { companies.remove(company.name) } else { companies.insert(company.name) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: on ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(on ? Theme.fill : Color.secondary)
                                Text(company.name).font(.system(size: 12.5))
                                Spacer()
                                Text("\(company.count)").font(Theme.mono(11, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).frame(height: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plainHand)
                    }
                }
            }
            .frame(height: 220)
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            .disabled(section != .installed)
        }
        .padding(16)
        .frame(width: 320)
    }

    // MARK: List

    private var installed: some View {
        Group {
            if state.isScanningApps && state.apps.isEmpty {
                ProgressView("Scanning applications…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                EmptyHint(systemImage: "app.dashed", title: "No applications found",
                          subtitle: query.isEmpty && companies.isEmpty ? "Run a scan to list installed apps and their sizes." : "Nothing matches the search or filter.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { app in
                            HoverRow {
                                AppRow(app: app, company: Self.company(of: app),
                                       fraction: largest > 0 ? Double(app.sizeBytes) / Double(largest) : 0,
                                       volume: state.volume) {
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
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let company: String?
    let fraction: Double
    let volume: VolumeInfo
    let onUninstall: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            FileIcon(path: app.path.path, size: 38)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.name).fontWeight(.medium)
                    if let company { Text(company).font(.caption).foregroundStyle(Theme.faint) }
                    if app.isSystem {
                        Text("System").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.secondary.opacity(0.18), in: Rectangle()).foregroundStyle(.secondary)
                    }
                }
                MeterBar(fraction: fraction, tint: app.isSystem ? Theme.systemColor : Theme.mediaColor, height: 5)
                    .frame(maxWidth: 320)
            }
            DiskShareDonut(appBytes: app.sizeBytes, volume: volume, tint: app.isSystem ? Theme.systemColor : Theme.mediaColor)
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

/// How much of the whole disk an app takes: its share in colour, everything else stored in grey,
/// and free space left empty.
private struct DiskShareDonut: View {
    let appBytes: Int64
    let volume: VolumeInfo
    let tint: Color

    var body: some View {
        let total = Double(max(1, volume.total))
        let app = min(1, Double(appBytes) / total)
        let used = min(1, Double(volume.used) / total)
        ZStack {
            Circle().trim(from: app, to: max(app, used))
                .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 5, lineCap: .butt))
            Circle().trim(from: 0, to: max(app, 0.006))
                .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .butt))
        }
        .rotationEffect(.degrees(-90))
        .frame(width: 24, height: 24)
        .help(String(format: "%.1f%% of the disk; everything else stored takes %.0f%%", app * 100, max(0, used - app) * 100))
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
                GhostButton(title: "Cancel", icon: "xmark") { dismiss() }
                PillButton(title: "Reset App", icon: "arrow.counterclockwise", tint: Theme.cachesColor) { performReset() }
                    .disabled(selectedLeftovers.isEmpty)
                    .help("Remove the selected settings and data but keep the app — like a fresh install")
                PillButton(title: "Uninstall", icon: "trash", tint: Theme.pressureRed) { performUninstall() }
                    .disabled(fixing)
            }
        }
        .padding(22)
        .frame(width: 560)
        .focusEffectDisabled()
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
            // App Store apps (iPhone and iPad apps above all) refuse a change of owner even with the
            // password. Finder can still move them to the Trash, asking for the password itself.
            let viaFinder: String?? = result == .done || result == .cancelled ? nil : AppManager.trashWithFinder(target)
            await MainActor.run {
                fixing = false
                switch (result, viaFinder) {
                case (.done, _): performUninstall()
                case (.cancelled, _): break   // keep the message so they can try again
                case (_, .some(.none)):
                    // Finder moved the app; move its selected leftovers the usual way.
                    let total = totalToRemove
                    _ = UserFilesScanner.moveToTrash(selectedLeftovers)
                    state.apps.removeAll { $0.id == target.id }
                    state.notify("Moved \(target.name) (\(Format.bytes(total))) to Trash", .success)
                    dismiss()
                case (_, .some(.some(let detail))) where detail.isEmpty: break   // password prompt cancelled
                case (_, .some(.some(let detail))): problem = .uninstall(.failed(detail))
                case (.failed(let detail), _): problem = .uninstall(.failed(detail))
                default: problem = .uninstall(.needsAppManagement(app: target.name))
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
