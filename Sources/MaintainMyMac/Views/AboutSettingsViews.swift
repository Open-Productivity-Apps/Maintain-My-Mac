import SwiftUI
import AppKit

// MARK: - About

/// About Maintain My Mac: the version, the author, and credits for what the app is built with and runs.
struct AboutView: View {
    private let builtWith = ["Swift", "SwiftUI", "AppKit", "Swift Charts", "SF Symbols", "SF Pro & SF Mono",
                             "SQLite", "Swift Package Manager"]
    /// Apple's command-line tools that maintenance, privacy and threat checks call.
    private let systemTools = ["diskutil", "tmutil", "mdutil", "dscacheutil", "lsregister", "qlmanage", "atsutil",
                               "periodic", "tccutil", "launchctl", "osascript"]

    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Head: the mark, the name and the exact version, like MyBI's About.
            HStack(alignment: .center, spacing: 16) {
                AppMark(size: 64)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Maintain My Mac").font(Theme.display(26))
                    Text("Version \(AppInfo.version ?? "—")\(AppInfo.build.map { " (Build \($0))" } ?? "")")
                        .font(Theme.mono(11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plainHand)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
            }
            .padding(.horizontal, 30).padding(.top, 26).padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Facts, as a definition list.
                    VStack(spacing: 0) {
                        fact("Product", "Maintain My Mac, an open-source Mac cleaner")
                        fact("Author", "Siddharth Sharma")
                        fact("Licence", "MIT")
                        fact("Copyright", "© 2026 The Maintain My Mac Contributors")
                        fact("Privacy", "Runs on this Mac. No accounts, no telemetry. It goes online only when you ask App Updater or Dependencies Updater to check.")
                    }
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))

                    WhatsNewSection().padding(.top, 22)

                    CreditSection(number: 1, title: "Built with") { Tags(items: builtWith) }
                    CreditSection(number: 2, title: "macOS tools it runs") {
                        VStack(alignment: .leading, spacing: 9) {
                            Tags(items: systemTools, commands: true)
                            Text("Maintenance, privacy and threat checks call Apple's own command-line tools.")
                                .font(.caption).foregroundStyle(Theme.faint)
                        }
                    }
                    CreditSection(number: 3, title: "Themes") {
                        Text("Colour palettes from MyBI. Okabe-Ito by Masataka Okabe and Kei Ito.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 30)
            }
            .scrollIndicators(.never)

            HStack(spacing: 8) {
                GhostButton(title: "GitHub", icon: "arrow.up.right") { NSWorkspace.shared.open(AppInfo.repository) }
                GhostButton(title: "Release Notes", icon: "arrow.up.right") { NSWorkspace.shared.open(AppInfo.releases) }
                Spacer(minLength: 8)
                Text("MIT LICENSE").font(Theme.mono(10.5)).tracking(1).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 30).padding(.top, 18).padding(.bottom, 24)
        }
        .frame(width: 560)
        .background(Theme.canvas)
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label.uppercased()).font(Theme.mono(10, weight: .medium)).tracking(0.9).foregroundStyle(Theme.faint)
                .frame(width: 84, alignment: .leading)
            Text(value).font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

/// "02 / BUILT WITH" and a hairline, then the content.
private struct CreditSection<Content: View>: View {
    let number: Int
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Eyebrow(number: number, text: title).fixedSize()
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            content()
        }
        .padding(.top, 24)
    }
}

/// Square hairline tags that wrap onto new lines. Command names keep their lowercase.
private struct Tags: View {
    let items: [String]
    var commands = false
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { item in
                Text(commands ? item : item.uppercased())
                    .font(Theme.mono(10.5)).tracking(commands ? 0.2 : 0.8)
                    .foregroundStyle(Theme.ink.opacity(0.85))
                    .padding(.horizontal, 8).frame(height: 24)
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            }
        }
    }
}

// MARK: - Settings

/// Settings: light, dark or the system's appearance, and the colour theme.
/// Settings, shown as a popup over the main window (⌘, or the gear in the top bar).
struct SettingsView: View {
    enum Tab: Hashable { case general, appearance, accessibility }
    var close: () -> Void = {}

    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var state = AppState.shared
    @State private var tab: Tab = .general
    @AppStorage(BackgroundPrefs.keepRunningKey) private var keepRunning = true
    @AppStorage(BackgroundPrefs.memoryAlertsKey) private var memoryAlerts = true
    @AppStorage(BackgroundPrefs.junkAlertsKey) private var junkAlerts = true
    @AppStorage(BackgroundPrefs.junkThresholdKey) private var junkThresholdGB = 2
    @AppStorage(TopBarPrefs.cpuKey) private var showCPU = true
    @AppStorage(TopBarPrefs.memoryKey) private var showMemory = true
    @AppStorage(TopBarPrefs.storageKey) private var showStorage = true
    @AppStorage(TopBarPrefs.batteryKey) private var showBattery = true
    @AppStorage(TopBarPrefs.styleKey) private var topBarStyle = TopBarPrefs.Style.bar.rawValue
    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text("Settings").font(Theme.display(22))
                Spacer()
                Segmented(items: [.init(value: .general, title: "General", icon: "gearshape"),
                                  .init(value: .appearance, title: "Appearance", icon: "paintpalette"),
                                  .init(value: .accessibility, title: "Accessibility", icon: "accessibility")],
                          selection: $tab)
                    .fixedSize()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plainHand)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
            }
            .padding(.horizontal, 30).padding(.top, 26).padding(.bottom, 6)

            ScrollView {
                switch tab {
                case .general: general
                case .appearance: appearance
                case .accessibility: accessibility
                }
            }
            .scrollIndicators(.never)
            .padding(.horizontal, 30).padding(.bottom, 28)
        }
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.canvas)
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 0) {
            CreditSection(number: 1, title: "In the background") {
                VStack(spacing: 0) {
                    SettingRow(title: "Keep running in the menu bar",
                               detail: "Closing the window leaves Maintain My Mac in the menu bar, so alerts keep coming.",
                               isOn: $keepRunning)
                    SettingRow(title: "Open at login",
                               detail: AppState.canOpenAtLogin ? "Starts quietly in the menu bar when you log in."
                                                               : "Available in the installed app, not in a development build.",
                               isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                        .disabled(!AppState.canOpenAtLogin)
                    SettingRow(title: "Memory alerts",
                               detail: "When memory pressure stays elevated, with the apps using the most and a way to free it up.",
                               isOn: $memoryAlerts)
                    SettingRow(title: "Junk alerts",
                               detail: "When System Junk that's safe to remove passes the size below. Checked every 6 hours.",
                               isOn: $junkAlerts) {
                        HStack(spacing: -1) {
                            ForEach(BackgroundPrefs.junkThresholds, id: \.self) { gb in
                                ChoiceButton(title: "\(gb) GB", selected: junkThresholdGB == gb) { junkThresholdGB = gb }
                            }
                        }
                        .disabled(!junkAlerts)
                        .opacity(junkAlerts ? 1 : 0.45)
                    }
                }
                .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            }
            CreditSection(number: 2, title: "Top bar") {
                VStack(alignment: .leading, spacing: 12) {
                    // Each reading switches on and off by itself, so they sit apart rather than as one choice.
                    HStack(spacing: 8) {
                        ChoiceButton(title: "CPU", selected: showCPU, width: 86) { showCPU.toggle() }
                        ChoiceButton(title: "Memory", selected: showMemory, width: 86) { showMemory.toggle() }
                        ChoiceButton(title: "Storage", selected: showStorage, width: 86) { showStorage.toggle() }
                        if AppState.hasBattery {
                            ChoiceButton(title: "Battery", selected: showBattery, width: 86) { showBattery.toggle() }
                        }
                    }
                    HStack(spacing: 10) {
                        Text("STYLE").font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
                        HStack(spacing: -1) {
                            ForEach(TopBarPrefs.Style.allCases) { s in
                                ChoiceButton(title: s.title, selected: topBarStyle == s.rawValue, width: 70) { topBarStyle = s.rawValue }
                            }
                        }
                    }
                    Text("Live readings next to the page path. Bars run along the bottom of each reading; Fill shades the whole reading to its level.")
                        .font(.caption).foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 0) {
            CreditSection(number: 1, title: "Theme") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(Look.allCases) { look in
                            LookCard(look: look, selected: theme.look == look) { theme.look = look }
                        }
                    }
                    Text("The look: shapes, buttons and background. Colours are chosen separately below.")
                        .font(.caption).foregroundStyle(Theme.faint)
                }
            }
            CreditSection(number: 2, title: "Colours") {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(Palette.all) { palette in
                            PaletteCard(palette: palette, selected: theme.paletteID == palette.id) {
                                theme.paletteID = palette.id
                            }
                        }
                    }
                    Text("Original and Classic are from isiddharthasharma's site; the rest are MyBI's palettes, including Frutiger Aero. Each has a light and a dark version, and works with any theme.")
                        .font(.caption).foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            CreditSection(number: 3, title: "Mode") {
                HStack(spacing: -1) {
                    ForEach(ThemeStore.Mode.allCases) { mode in
                        ModeButton(mode: mode, selected: theme.mode == mode) { theme.mode = mode }
                    }
                }
            }
        }
    }

    private var accessibility: some View {
        VStack(alignment: .leading, spacing: 0) {
            CreditSection(number: 1, title: "Text and reading") {
                VStack(alignment: .leading, spacing: 12) {
                    choice("Text size", [("Default", 1.0), ("Large", 1.125), ("Larger", 1.25)], theme.a11y.zoom) { theme.a11y.zoom = $0 }
                    choice("Typeface", [("Default", "default"), ("Plain", "plain"), ("Rounded", "rounded")], theme.a11y.typeface) { theme.a11y.typeface = $0 }
                    Text("Text size zooms the whole window, so the window grows with it. Plain and Rounded replace the monospaced labels.")
                        .font(.caption).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            CreditSection(number: 2, title: "Colour") {
                VStack(alignment: .leading, spacing: 12) {
                    choice("Contrast", [("Default", false), ("High", true)], theme.a11y.contrast) { theme.a11y.contrast = $0 }
                    choice("Colour-blind correction", [("Off", nil), ("Protan", "protan"), ("Deutan", "deutan"), ("Tritan", "tritan")], theme.a11y.cvd) { theme.a11y.cvd = $0 }
                    choice("Saturation", [("Default", 1.0), ("Low", 0.35), ("Greyscale", 0.0)], theme.a11y.saturation) { theme.a11y.saturation = $0 }
                    choice("Invert colours", [("Off", false), ("On", true)], theme.a11y.invert) { theme.a11y.invert = $0 }
                    Text("Colour-blind correction swaps red, green and yellow for Okabe-Ito colours that stay apart for each type of colour vision.")
                        .font(.caption).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            CreditSection(number: 3, title: "Motion and focus") {
                VStack(alignment: .leading, spacing: 12) {
                    choice("Motion", [("System", false), ("Reduced", true)], theme.a11y.reduceMotion) { theme.a11y.reduceMotion = $0 }
                    choice("Focus ring", [("Hidden", false), ("Shown", true)], theme.a11y.showFocus) { theme.a11y.showFocus = $0 }
                    HStack {
                        Text("Pointer size, VoiceOver and more are in macOS's own settings.").font(.caption).foregroundStyle(Theme.faint)
                        Spacer()
                        Button("System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                    }
                    Button("Reset accessibility") { theme.a11y = A11y() }
                        .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                }
            }
        }
    }

    /// A label and a joined row of options, the selected one filled.
    private func choice<V: Equatable>(_ label: String, _ options: [(String, V)], _ current: V, set: @escaping (V) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 12.5, weight: .medium)).frame(width: 170, alignment: .leading)
            HStack(spacing: -1) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    ChoiceButton(title: option.0, selected: option.1 == current, width: 92) { set(option.1) }
                }
            }
        }
    }
}

/// A theme: a small drawing of its shape and finish, its name and a line about it.
private struct LookCard: View {
    let look: Look
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if look == .frutiger {
                        LinearGradient(colors: [Color(red: 0.75, green: 0.9, blue: 1), Color(red: 0.88, green: 0.97, blue: 0.86)],
                                       startPoint: .top, endPoint: .bottom)
                    } else {
                        Theme.sunken
                    }
                    RoundedRectangle(cornerRadius: look.radius * 0.6, style: .continuous)
                        .fill(look == .classic ? Color(red: 0.15, green: 0.39, blue: 0.92) : look == .frutiger ? Color(red: 0, green: 0.4, blue: 0.7) : Theme.fill)
                        .overlay {
                            if look == .frutiger {
                                RoundedRectangle(cornerRadius: look.radius * 0.6, style: .continuous)
                                    .fill(LinearGradient(colors: [.white.opacity(0.5), .clear], startPoint: .top, endPoint: .center))
                            }
                        }
                        .frame(width: 70, height: 20)
                }
                .frame(height: 56)
                .clipShape(RoundedRectangle(cornerRadius: look.radius * 0.5, style: .continuous))
                Text(look.title).font(.system(size: 12.5, weight: .semibold))
                Text(look.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .overlay(Rectangle().strokeBorder(selected ? Theme.fill : Theme.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
    }
}

/// One switch in a hairline list: title, a line of explanation, and optional controls below.
private struct SettingRow<Extra: View>: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    @ViewBuilder var extra: () -> Extra

    init(title: String, detail: String, isOn: Binding<Bool>, @ViewBuilder extra: @escaping () -> Extra) {
        self.title = title; self.detail = detail; self._isOn = isOn; self.extra = extra
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                extra().padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DSToggle(isOn: $isOn)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1).padding(.horizontal, 0) }
    }
}

extension SettingRow where Extra == EmptyView {
    init(title: String, detail: String, isOn: Binding<Bool>) {
        self.init(title: title, detail: detail, isOn: isOn) { EmptyView() }
    }
}

/// A small square choice in a joined row (the junk alert size).
private struct ChoiceButton: View {
    let title: String
    let selected: Bool
    var width: CGFloat = 62
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title.uppercased()).font(Theme.mono(10.5, weight: .semibold)).tracking(0.6)
                .foregroundStyle(selected ? Theme.onFill : Theme.ink.opacity(0.85))
                .frame(width: width, height: 26)
                .background(Rectangle().fill(selected ? Theme.fill : .clear))
                .overlay(Rectangle().strokeBorder(selected ? Theme.fill : Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .focusEffectDisabled()
        .zIndex(selected ? 1 : 0)
    }
}

private struct ModeButton: View {
    let mode: ThemeStore.Mode
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: mode.icon).font(.system(size: 12, weight: .semibold))
                Text(mode.title.uppercased()).font(Theme.mono(11, weight: .semibold)).tracking(0.9)
            }
            .foregroundStyle(selected ? Theme.onFill : Theme.ink.opacity(0.85))
            .frame(width: 128, height: 34)
            .background(Rectangle().fill(selected ? Theme.fill : Theme.ink.opacity(hover ? 0.06 : 0)))
            .overlay(Rectangle().strokeBorder(selected ? Theme.fill : Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .zIndex(selected ? 1 : 0)
    }
}

/// A palette: its swatches across the top, then its name and author. The chosen one is outlined in
/// the fill colour and ticked.
private struct PaletteCard: View {
    let palette: Palette
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(palette.swatches.enumerated()), id: \.offset) { _, hex in
                        Rectangle().fill(Color(nsColor: .hex(hex)))
                    }
                }
                .frame(height: 12)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(palette.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(palette.author.uppercased()).font(Theme.mono(9.5)).tracking(0.8)
                            .foregroundStyle(Theme.faint).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Theme.onFill)
                            .frame(width: 18, height: 18)
                            .background(Rectangle().fill(Theme.fill))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .background(Rectangle().fill(Theme.ink.opacity(hover && !selected ? 0.05 : 0)))
            .overlay(Rectangle().strokeBorder(selected ? Theme.fill : Theme.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(palette.summary)
    }
}

/// Opens one of the app's windows from a menu.
struct OpenWindowButton: View {
    let title: String
    let id: String
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button(title) { openWindow(id: id) }
    }
}
