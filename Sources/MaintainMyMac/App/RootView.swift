import SwiftUI
import AppKit

/// The main window: the app's own sidebar and page header, drawn on the canvas like the rest of the
/// app. The window has no system title bar or toolbar (see `.windowStyle(.hiddenTitleBar)`), because
/// those always draw a frosted band of their own over the page and sidebar.
struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsManager
    @AppStorage("sidebarVisible") private var sidebarVisible = true
    @ObservedObject private var theme = ThemeStore.shared

    var body: some View {
        window
            // Settings opens as a popup: the window behind it blurs and stops taking clicks.
            .blur(radius: popupOpen ? 10 : 0)
            .allowsHitTesting(!popupOpen)
            .overlay { if popupOpen { popup } }
            .animation(.easeOut(duration: 0.2), value: popupOpen)
            .id(theme.renderKey)   // colours resolve as views are built, so a new palette or look needs fresh views
            .modifier(AccessibleRoot())
            .tint(Theme.accent)
            .navigationTitle(state.selectedTab.title)   // the window's name in the Window menu and Mission Control
            // Welcome on first launch: a native sheet on the window.
            .sheet(isPresented: Binding(get: { !permissions.setupComplete }, set: { _ in })) {
                OnboardingView().environmentObject(permissions)
            }
            // Coming back from System Settings: pick up a newly granted Full Disk Access right away.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                permissions.refreshStatuses()
            }
            .background(MainWindowAccessor())
            .modifier(CaptureWindowOpener())
            .onAppear {
                #if DEBUG
                if ScreenshotRenderer.isActive { return }
                #endif
                state.startMonitoring()
                state.memory.attach()   // live readings while the window is open
                // After an update (and once the welcome is done), say what changed.
                if permissions.setupComplete && WhatsNew.shouldShow { state.showWhatsNew = true }
                permissions.runStartupFlow()
            }
            .onDisappear {
                #if DEBUG
                if ScreenshotRenderer.isActive { return }
                #endif
                state.memory.detach()
            }
    }

    private var popupOpen: Bool { state.showSettings || state.showAbout || state.showWhatsNew }

    /// Settings, About and What's New open over the window, which blurs behind them. What's New
    /// closes only through its Close button (it carries a choice); the others also close by
    /// clicking outside.
    private var popup: some View {
        ZStack {
            Color.black.opacity(0.28)
                .contentShape(Rectangle())
                .onTapGesture { state.showSettings = false; state.showAbout = false }
            Group {
                if state.showWhatsNew {
                    WhatsNewModal { forGood in
                        WhatsNew.dismiss(forGood: forGood)
                        state.showWhatsNew = false
                    }
                } else if state.showAbout {
                    AboutView { state.showAbout = false }
                } else {
                    SettingsView { state.showSettings = false }
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 40, y: 16)
            .padding(.vertical, 40)
            .transition(.scale(scale: 0.97).combined(with: .opacity))
        }
        .ignoresSafeArea()
    }

    private var window: some View {
        HStack(spacing: 0) {
            // Folded, the sidebar becomes a strip of icons; hovering one names it.
            Group {
                if sidebarVisible { Sidebar().frame(width: Self.sidebarWidth) }
                else { SidebarRail().frame(width: Self.railWidth) }
            }
            .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }
            VStack(spacing: 0) {
                PageHeader()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        ToastView(toast: Binding(get: { state.toast }, set: { state.toast = $0 }))
                            .padding(.bottom, 18).padding(.horizontal, 24)
                    }
            }
        }
        .overlay(alignment: .topLeading) {
            SidebarToggle {
                withAnimation(.easeInOut(duration: 0.22)) { sidebarVisible.toggle() }
            }
            .padding(.leading, 80).padding(.top, 4)
        }
        // The rail's hover card is drawn here, above everything, so nothing clips it.
        .overlayPreferenceValue(RailHoverKey.self) { hovered in
            GeometryReader { geo in
                if let (tab, anchor) = hovered.first.map({ ($0.key, $0.value) }) {
                    let rect = geo[anchor]
                    RailTooltip(tab: tab)
                        .fixedSize()
                        .position(x: rect.maxX + 14 + 130, y: rect.midY)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .background(AppBackground())
        .ignoresSafeArea(.container, edges: .top)
    }

    static let sidebarWidth: CGFloat = 236
    static let railWidth: CGFloat = 64
    /// The strip at the top that holds the window buttons and the sidebar toggle.
    static let chromeHeight: CGFloat = 28
    /// The band below it: the app's name in the sidebar, the page title beside it, one hairline under both.
    static let bandHeight: CGFloat = 48

    @ViewBuilder private var detail: some View {
        switch state.selectedTab {
        case .checkup: CheckupView()
        case .junk: JunkView()
        case .privacy: PrivacyView()
        case .threats: ThreatsView(store: state.threats)
        case .permissions: PermissionsAuditView()
        case .maintenance: MaintenanceView(store: state.maintenance)
        case .login: LoginAppsView()
        case .memory: RAMView()
        case .battery: BatteryView()
        case .disk: DiskView()
        case .apps: AppManagerView()
        case .updates: UpdatesView(store: state.updates)
        case .dependencies: DependenciesView(store: state.dependencies)
        case .clutter: ClutterView(store: state.clutter)
        case .duplicates: DuplicatesView()
        case .storage: StorageView()
        case .shredder: ShredderView()
        }
    }
}

// MARK: - Window chrome

/// Empty chrome moves the window as a title bar would, and a double-click does what the person chose
/// in Desktop & Dock (zoom by default).
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
            } else {
                window.performDrag(with: event)
            }
        }
    }
}

/// Shows or hides the sidebar. It sits beside the window buttons, where macOS puts its own.
private struct SidebarToggle: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(hover ? .primary : .secondary)
                .frame(width: 26, height: 22)
                .background(Rectangle().fill(Theme.ink.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .onHover { hover = $0 }
        .keyboardShortcut("s", modifiers: [.control, .command])
        .focusEffectDisabled()   // it would take the first focus ring when the window opens
        .help("Show or hide the sidebar (⌃⌘S)")
    }
}

/// The top bar: a navigator (previous and next page, and where you are) on the left; the disk and
/// memory readouts, the light/dark selector and Settings on the right. A hairline below continues
/// the one under the app's name in the sidebar.
private struct PageHeader: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: MemoryMonitor   // the readouts follow every sample
    @ObservedObject private var stats = AppState.shared.stats
    @AppStorage(TopBarPrefs.cpuKey) private var showCPU = true
    @AppStorage(TopBarPrefs.memoryKey) private var showMemory = true
    @AppStorage(TopBarPrefs.storageKey) private var showStorage = true
    @AppStorage(TopBarPrefs.batteryKey) private var showBattery = true
    @AppStorage(TopBarPrefs.styleKey) private var style = TopBarPrefs.Style.bar.rawValue

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            PageNavigator()
            Spacer(minLength: 16)
            let fill = style == TopBarPrefs.Style.fill.rawValue
            // Each reading opens the page that explains it.
            if showCPU {
                go(.threats) {
                    TopReadout(icon: "cpu", label: "CPU", value: Format.percent(stats.cpu),
                               fraction: stats.cpu, tint: cpuTint, fill: fill)
                }
                .help("Processor in use, all cores. Click for Threat Check")
            }
            if showMemory {
                go(.memory) {
                    TopReadout(icon: "memorychip.fill", label: "RAM", value: Format.percent(memory.snapshot.usedFraction),
                               fraction: memory.snapshot.usedFraction, tint: memory.snapshot.pressure.color, fill: fill)
                }
                .help("Memory in use · pressure \(memory.snapshot.pressure.label.lowercased()). Click for Memory")
            }
            if showStorage {
                go(.disk) {
                    TopReadout(icon: "internaldrive.fill", label: "Disk", value: Format.percent(state.volume.usedFraction),
                               fraction: state.volume.usedFraction, tint: Theme.brand, fill: fill)
                }
                .help("Startup disk used · \(Format.bytes(state.volume.available)) free. Click for Storage")
            }
            if showBattery, AppState.hasBattery, let b = stats.battery {
                go(.battery) {
                    TopReadout(icon: b.charging ? "battery.100percent.bolt" : "battery.75percent", label: "",
                               value: "\(b.percent)%" + (b.watts.map { String(format: " · %.1fW", abs($0)) } ?? ""),
                               fraction: Double(b.percent) / 100,
                               tint: b.percent <= 20 && !b.onAC ? Theme.pressureRed : Theme.pressureGreen, fill: fill)
                }
                .help((b.charging ? "Battery charging" : b.onAC ? "On power adapter" : "Battery · power being drawn") + ". Click for Battery")
            }
            ThemeModePicker().padding(.leading, 8)
        }
        .padding(.leading, 18).padding(.trailing, 18)
        .frame(height: RootView.bandHeight)
        .padding(.top, RootView.chromeHeight)
        .background(WindowDragArea())
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .task {
            #if DEBUG
            if ScreenshotRenderer.isActive { return }   // keep the sample disk
            #endif
            // Free space changes as you work; a minute is plenty for a readout.
            while !Task.isCancelled {
                state.refreshVolume()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func go<Label: View>(_ tab: SidebarTab, @ViewBuilder label: () -> Label) -> some View {
        Button { state.selectedTab = tab } label: { label() }
            .buttonStyle(.plainHand)
            .focusEffectDisabled()
    }

    private var cpuTint: Color {
        stats.cpu > 0.85 ? Theme.pressureRed : stats.cpu > 0.6 ? Theme.pressureYellow : Theme.developerColor
    }
}

/// What the top bar shows, set in Settings › Top bar.
enum TopBarPrefs {
    static let cpuKey = "topbar.cpu"
    static let memoryKey = "topbar.memory"
    static let storageKey = "topbar.storage"
    static let batteryKey = "topbar.battery"
    static let styleKey = "topbar.style"
    enum Style: String, CaseIterable, Identifiable {
        case bar, fill
        var id: String { rawValue }
        var title: String { self == .bar ? "Bars" : "Fill" }
    }
}

/// A live reading in the top bar: icon, label and value, with a bar along the bottom or the whole
/// chip filled to the level. Both move smoothly to each new reading.
private struct TopReadout: View {
    let icon: String
    let label: String
    let value: String
    let fraction: Double
    let tint: Color
    let fill: Bool

    var body: some View {
        let f = min(1, max(0, fraction))
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10.5)).foregroundStyle(tint)
            Text((label.isEmpty ? value : "\(label) \(value)").uppercased())
                .font(Theme.mono(10.5)).tracking(0.8).monospacedDigit()
                .foregroundStyle(.secondary)
                // No animated digits: they change every 2 s, and each transition rasterised the
                // text at new in-between sizes, which grew Core Graphics' glyph cache without end.
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(alignment: .leading) {
            GeometryReader { geo in
                if fill {
                    Rectangle().fill(tint.opacity(0.2)).frame(width: geo.size.width * f)
                } else {
                    Rectangle().fill(tint).frame(width: geo.size.width * f, height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
        .animation(.easeInOut(duration: 0.6), value: f)
    }
}

/// Previous and next page (⌘[ and ⌘]), in sidebar order, and the path to this one: "/ CLEANUP / SYSTEM JUNK".
private struct PageNavigator: View {
    @EnvironmentObject var state: AppState
    private let tabs = SidebarTab.allCases.filter(\.isAvailable)
    private var index: Int { tabs.firstIndex(of: state.selectedTab) ?? 0 }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: -1) {
                ChromeButton(icon: "chevron.left", help: "Previous page (⌘[)") { go(-1) }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(index == 0)
                ChromeButton(icon: "chevron.right", help: "Next page (⌘])") { go(1) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(index == tabs.count - 1)
            }
            path.help(state.selectedTab.subtitle)
        }
    }

    private var path: some View {
        let tab = state.selectedTab
        return HStack(spacing: 8) {
            if !tab.section.rawValue.isEmpty {
                Text("/").foregroundStyle(.quaternary)
                Text(tab.section.rawValue.uppercased()).foregroundStyle(Theme.faint)
            }
            Text("/").foregroundStyle(.quaternary)
            Text(tab.title.uppercased()).foregroundStyle(Theme.ink)
        }
        .font(Theme.mono(11.5, weight: .semibold))
        .tracking(1)
        .lineLimit(1)
    }

    private func go(_ step: Int) {
        let next = index + step
        guard tabs.indices.contains(next) else { return }
        state.selectedTab = tabs[next]
    }
}

/// System, light or dark, as three square buttons; the chosen one takes the palette's fill.
/// Appearance: one button that cycles System → Light → Dark, and a dropdown beside it with the
/// same three choices.
private struct ThemeModePicker: View {
    @ObservedObject private var theme = ThemeStore.shared
    @State private var hover = false

    var body: some View {
        HStack(spacing: -1) {
            Button { theme.mode = theme.mode.next } label: {
                Image(systemName: theme.mode.icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.onFill)
                    .frame(width: 28, height: 26)
                    .background(Rectangle().fill(Theme.fill.opacity(hover ? 0.88 : 1)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plainHand)
            .focusEffectDisabled()
            .onHover { hover = $0 }
            .help("Appearance: \(theme.mode.title). Click for \(theme.mode.next.title).")

            Menu {
                Picker("Appearance", selection: $theme.mode) {
                    ForEach(ThemeStore.Mode.allCases) { mode in
                        Label(mode.title, systemImage: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 20, height: 26)
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            .handCursor()
            .help("Choose appearance")
        }
    }
}

/// A square hairline icon button for the top bar.
private struct ChromeButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(hover && enabled ? Theme.ink : Color.secondary)
                .frame(width: 28, height: 26)
                .background(Rectangle().fill(Theme.ink.opacity(hover && enabled ? 0.07 : 0)))
                .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(help)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            // The window buttons and the sidebar toggle sit in the strip; the app's name below it.
            // Standard-width type: the wide display face crowded the 236pt column.
            HStack(spacing: 9) {
                AppMark(size: 22)
                Text("Maintain My Mac").font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(height: RootView.bandHeight)
            .padding(.top, RootView.chromeHeight)
            .background(WindowDragArea())
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element.id) { index, section in
                        if !section.rawValue.isEmpty {
                            HStack(spacing: 8) {
                                Eyebrow(number: index, text: section.rawValue).fixedSize()
                                Rectangle().fill(Theme.line).frame(height: 1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.top, index == 0 ? 8 : 16).padding(.bottom, 5)
                        }
                        ForEach(section.tabs) { tab in
                            SidebarRow(tab: tab, selected: state.selectedTab == tab, badge: badge(for: tab)) {
                                state.selectedTab = tab
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 14)
            }
            SidebarFooter()
        }
    }

    private func badge(for tab: SidebarTab) -> (count: Int, tint: Color)? {
        switch tab {
        case .memory where !state.memory.leakSuspects.isEmpty: return (state.memory.leakSuspects.count, Theme.cachesColor)
        case .threats where !state.threats.threats.isEmpty: return (state.threats.threats.count, Theme.pressureRed)
        case .updates where !state.updates.updates.isEmpty: return (state.updates.updates.count, Theme.appsColor)
        case .dependencies where state.dependencies.totalOutdated > 0: return (state.dependencies.totalOutdated, Theme.developerColor)
        default: return nil
        }
    }
}

/// One page in the sidebar: its glyph in a hairline square and a monospaced label. The selected
/// page takes the palette's fill, like the active item in the site's navigation.
private struct SidebarRow: View {
    let tab: SidebarTab
    let selected: Bool
    let badge: (count: Int, tint: Color)?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(selected ? Theme.onFill : tab.tint)
                    .frame(width: 22, height: 22)
                    .overlay(Rectangle().strokeBorder(selected ? Theme.onFill.opacity(0.3) : Theme.line, lineWidth: 1))
                Text(tab.title.uppercased())
                    .font(Theme.mono(11, weight: selected ? .semibold : .medium))
                    .tracking(0.7)
                    // Long names (Dependencies Updater) tighten a little instead of being cut off.
                    .allowsTightening(true).minimumScaleFactor(0.82)
                    .foregroundStyle(selected ? Theme.onFill : Theme.ink.opacity(hover ? 1 : 0.8))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text("\(badge.count)")
                        .font(Theme.mono(10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 17)
                        .background(Rectangle().fill(badge.tint))
                }
            }
            .padding(.leading, 5).padding(.trailing, 8)
            .frame(height: 32)
            .background(Rectangle().fill(selected ? Theme.fill : Theme.ink.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SidebarFooter: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsManager
    @Environment(\.openWindow) private var openWindow
    @AppStorage(BackgroundPrefs.loginPromptDismissedKey) private var loginPromptDismissed = false
    /// The login prompt slides in a moment after the window opens, like a notification.
    @State private var promptReady = false

    private var showLoginPrompt: Bool {
        promptReady && permissions.setupComplete && permissions.fullDiskAccess
            && !state.launchAtLogin && !loginPromptDismissed && AppState.canOpenAtLogin
    }

    var body: some View {
        // The version always shows. Above it, one card at most: Full Disk Access while it's
        // missing, otherwise the offer to open at login until it's taken or declined.
        VStack(alignment: .leading, spacing: 10) {
            if !permissions.fullDiskAccess {
                accessCard
            } else if showLoginPrompt {
                LoginPromptCard {
                    state.setLaunchAtLogin(true)
                } dismiss: {
                    loginPromptDismissed = true
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Button {
                state.showSettings = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                    Text("SETTINGS").font(Theme.mono(10.5, weight: .medium)).tracking(0.9)
                    Spacer(minLength: 4)
                    Text("⌘,").font(Theme.mono(10)).foregroundStyle(Theme.faint)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plainHand)
            .help("Settings")
            Button {
                state.showAbout = true
            } label: {
                HStack(spacing: 6) {
                    Text(AppInfo.versionLabel).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: "info.circle").font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                }
                .font(Theme.mono(10.5)).tracking(0.4).lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plainHand)
            .help("About Maintain My Mac")
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .animation(.spring(duration: 0.4, bounce: 0.15), value: showLoginPrompt)
        .task {
            #if DEBUG
            if ScreenshotRenderer.isActive { return }   // README images show the plain footer
            #endif
            try? await Task.sleep(for: .seconds(1.5))
            promptReady = true
        }
    }

    private var accessCard: some View {
        Button {
            permissions.openFullDiskAccessSettings()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.cachesColor)
                    .frame(width: 26, height: 26)
                    .overlay(Rectangle().strokeBorder(Theme.cachesColor.opacity(0.45), lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text("LIMITED ACCESS").font(Theme.mono(10.5, weight: .semibold)).tracking(0.8)
                    Text("Click to grant Full Disk Access").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Rectangle().fill(Theme.cachesColor.opacity(0.08)))
            .overlay(Rectangle().strokeBorder(Theme.cachesColor.opacity(0.35), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
    }
}

/// "Open at login", offered in the sidebar's corner like a notification: with it, memory and junk
/// alerts keep coming while the window is closed.
private struct LoginPromptCard: View {
    let turnOn: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 26, height: 26)
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    Text("OPEN AT LOGIN").font(Theme.mono(10.5, weight: .semibold)).tracking(0.8)
                    Text("Get memory and junk alerts from the menu bar, even with this window closed.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 6) {
                Button(action: turnOn) { Text("Turn On").frame(maxWidth: .infinity) }
                    .buttonStyle(CraftButtonStyle(kind: .primary(nil)))
                Button(action: dismiss) { Text("Not Now").frame(maxWidth: .infinity) }
                    .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
            }
        }
        .padding(12)
        .background(Rectangle().fill(Theme.raised))
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    }
}


// MARK: - Folded sidebar

struct RailHoverKey: PreferenceKey {
    static let defaultValue: [SidebarTab: Anchor<CGRect>] = [:]
    static func reduce(value: inout [SidebarTab: Anchor<CGRect>], nextValue: () -> [SidebarTab: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The sidebar folded to its icons. Sections are separated by a hairline; hovering an icon shows
/// the page's name and what it does beside it.
private struct SidebarRail: View {
    @EnvironmentObject var state: AppState
    @State private var hovered: SidebarTab?

    var body: some View {
        VStack(spacing: 0) {
            AppMark(size: 24)
                .frame(height: RootView.bandHeight)
                .padding(.top, RootView.chromeHeight)
                .frame(maxWidth: .infinity)
                .background(WindowDragArea())
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 3) {
                    ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element.id) { index, section in
                        if index > 0 { Rectangle().fill(Theme.line).frame(width: 28, height: 1).padding(.vertical, 6) }
                        ForEach(section.tabs) { tab in
                            let selected = state.selectedTab == tab
                            Button { state.selectedTab = tab } label: {
                                Image(systemName: tab.systemImage)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(selected ? Theme.onFill : tab.tint)
                                    .frame(width: 40, height: 34)
                                    .background(Rectangle().fill(selected ? Theme.fill : Theme.ink.opacity(hovered == tab ? 0.07 : 0)))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plainHand)
                            .focusEffectDisabled()
                            .onHover { hovered = $0 ? tab : (hovered == tab ? nil : hovered) }
                            .anchorPreference(key: RailHoverKey.self, value: .bounds) { hovered == tab ? [tab: $0] : [:] }
                            .accessibilityLabel(tab.title)
                        }
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            Button { state.showSettings = true } label: {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 40, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plainHand)
            .help("Settings (⌘,)")
            .padding(.vertical, 8)
        }
    }
}

/// The page's name and what it does, beside a hovered rail icon.
private struct RailTooltip: View {
    let tab: SidebarTab
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tab.title.uppercased()).font(Theme.mono(11, weight: .semibold)).tracking(0.8)
            Text(tab.subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(width: 260, alignment: .leading)
        .background(Theme.raised)
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}
