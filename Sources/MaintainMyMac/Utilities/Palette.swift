import SwiftUI
import AppKit
import Combine

/// A colour theme. Every `Theme` surface, line, text and accent colour comes from the active palette,
/// in its light or dark variant.
struct Palette: Identifiable {
    struct Tokens {
        var canvas: NSColor, raised: NSColor, sunken: NSColor
        var line: NSColor, lineStrong: NSColor
        /// Body text.
        var ink: NSColor
        /// Accent for text and icons.
        var accent: NSColor
        /// Primary buttons and selections, and the text drawn on them.
        var fill: NSColor, onFill: NSColor

        /// A MyBI palette's tokens, mapped onto the app's.
        static func mybi(bg: UInt32, surface: UInt32, surface2: UInt32, border: UInt32, borderStrong: UInt32,
                         text: UInt32, accent: UInt32, selected: UInt32, selectedText: UInt32) -> Tokens {
            Tokens(canvas: .hex(bg), raised: .hex(surface), sunken: .hex(surface2),
                   line: .hex(border), lineStrong: .hex(borderStrong), ink: .hex(text),
                   accent: .hex(accent), fill: .hex(selected), onFill: .hex(selectedText))
        }
    }

    let id: String
    let name: String
    let author: String
    let summary: String
    let swatches: [UInt32]
    let light: Tokens
    let dark: Tokens

    /// The app's own: warm neutrals and isiddharthasharma's red.
    static let original = Palette(
        id: "original", name: "Original", author: "Maintain My Mac",
        summary: "Warm neutrals with a red accent, after isiddharthasharma's site.",
        swatches: [0xD6153F, 0xF23A62, 0x121316, 0xF2F1EE],
        light: Tokens(canvas: .hex(0xF2F1EE), raised: .hex(0xFAF9F7), sunken: .hex(0xE9E8E4),
                      line: .hex(0x101014, alpha: 0.12), lineStrong: .hex(0x101014, alpha: 0.26),
                      ink: .hex(0x121316), accent: .hex(0xC8103C), fill: .hex(0xD6153F), onFill: .hex(0xFFFFFF)),
        dark: Tokens(canvas: .hex(0x121316), raised: .hex(0x1A1B1F), sunken: .hex(0x0C0C0E),
                     line: .hex(0xF2F1EE, alpha: 0.11), lineStrong: .hex(0xF2F1EE, alpha: 0.24),
                     ink: .hex(0xF2F1EE), accent: .hex(0xF23A62), fill: .hex(0xD6153F), onFill: .hex(0xFFFFFF)))

    /// The site's Classic colours: the blue of its first version.
    static let classic = Palette(
        id: "classic", name: "Classic", author: "isiddharthasharma",
        summary: "The blue of the first version of isiddharthasharma's site.",
        swatches: [0x1D4ED8, 0x3B82F6, 0x60A5FA, 0xDBEAFE, 0x070D1A],
        light: .mybi(bg: 0xF5F9FF, surface: 0xFFFFFF, surface2: 0xE6EFFB, border: 0xD3DEEE, borderStrong: 0x9DB4D3,
                     text: 0x0A1525, accent: 0x2563EB, selected: 0x2563EB, selectedText: 0xFFFFFF),
        dark: .mybi(bg: 0x070D1A, surface: 0x0F1728, surface2: 0x0D1424, border: 0x1D2536, borderStrong: 0x3B4A68,
                    text: 0xE6EDF7, accent: 0x60A5FA, selected: 0x2563EB, selectedText: 0xFFFFFF))

    static let all: [Palette] = [original, classic] + mybi

    static func named(_ id: String?) -> Palette { all.first { $0.id == id } ?? original }

    /// Read by every `Theme` colour when it draws. Set through `ThemeStore`.
    static var active = named(UserDefaults.standard.string(forKey: ThemeStore.paletteKey))

    func tokens(dark isDark: Bool) -> Tokens { isDark ? dark : light }
}

extension NSColor {
    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false }
}

extension Color {
    /// A token of the active palette, resolved for light or dark each time it draws. High contrast
    /// strengthens the hairlines.
    static func palette(_ key: KeyPath<Palette.Tokens, NSColor>) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let tokens = Palette.active.tokens(dark: appearance.isDark)
            if LiveTheme.a11y.contrast {
                if key == \Palette.Tokens.line { return tokens.lineStrong }
                if key == \Palette.Tokens.lineStrong { return tokens.ink.withAlphaComponent(0.75) }
            }
            return tokens[keyPath: key]
        })
    }
}

/// The look, after isiddharthasharma's site: shapes, buttons and background. Colours are a
/// separate choice; each look starts on its own palette until another is picked.
enum Look: String, CaseIterable, Identifiable, Codable {
    case modern, classic, frutiger
    var id: String { rawValue }
    var title: String {
        switch self { case .modern: return "Modern"; case .classic: return "Classic"; case .frutiger: return "Frutiger Aero" }
    }
    var summary: String {
        switch self {
        case .modern: return "Square, hairline edges, monospaced labels."
        case .classic: return "Rounded corners and soft panels."
        case .frutiger: return "Glossy buttons, glass panels and a sky behind everything."
        }
    }
    var palette: String {
        switch self { case .modern: return "original"; case .classic: return "classic"; case .frutiger: return "frutiger-aero-1" }
    }
    var radius: CGFloat {
        switch self { case .modern: return 0; case .classic: return 7; case .frutiger: return 12 }
    }
}

/// Accessibility choices, after the site's Accessibility panel.
struct A11y: Codable, Hashable {
    var zoom: Double = 1            // 1, 1.125, 1.25
    var contrast = false
    var saturation: Double = 1      // 1, 0.35, 0
    var invert = false
    var cvd: String? = nil          // "protan", "deutan", "tritan"
    var reduceMotion = false
    var showFocus = false
    var typeface = "default"        // "default", "plain", "rounded"
}

/// What colour providers and fonts read while drawing, from any thread.
enum LiveTheme {
    nonisolated(unsafe) static var look: Look = Look(rawValue: UserDefaults.standard.string(forKey: ThemeStore.lookKey) ?? "") ?? .modern
    nonisolated(unsafe) static var a11y: A11y = UserDefaults.standard.data(forKey: ThemeStore.a11yKey)
        .flatMap { try? JSONDecoder().decode(A11y.self, from: $0) } ?? A11y()
}

/// The person's theme: light, dark or the system's, and the colour palette. Both are remembered.
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    nonisolated static let paletteKey = "palette"
    nonisolated static let modeKey = "appearance"
    nonisolated static let lookKey = "look"
    nonisolated static let a11yKey = "accessibility"

    enum Mode: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String {
            switch self { case .system: return "System"; case .light: return "Light"; case .dark: return "Dark" }
        }
        var icon: String {
            switch self { case .system: return "circle.lefthalf.filled"; case .light: return "sun.max"; case .dark: return "moon" }
        }
        var appearance: NSAppearance? {
            switch self { case .system: return nil; case .light: return NSAppearance(named: .aqua); case .dark: return NSAppearance(named: .darkAqua) }
        }
        var next: Mode {
            switch self { case .system: return .light; case .light: return .dark; case .dark: return .system }
        }
    }

    @Published var paletteID: String {
        didSet {
            UserDefaults.standard.set(paletteID, forKey: Self.paletteKey)
            Palette.active = Palette.named(paletteID)
        }
    }
    @Published var mode: Mode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey); applyMode() }
    }
    /// A look keeps the colours you picked; one still on the old look's own colours follows along.
    @Published var look: Look {
        didSet {
            UserDefaults.standard.set(look.rawValue, forKey: Self.lookKey)
            LiveTheme.look = look
            if paletteID == oldValue.palette { paletteID = look.palette }
        }
    }
    @Published var a11y: A11y {
        didSet {
            LiveTheme.a11y = a11y
            if let data = try? JSONEncoder().encode(a11y) { UserDefaults.standard.set(data, forKey: Self.a11yKey) }
            WindowRouter.applyZoom(a11y.zoom)
        }
    }
    /// Views rebuild when any of these change: colours resolve as views are built.
    var renderKey: String { "\(paletteID)|\(look.rawValue)|\(a11y.hashValue)" }

    var palette: Palette { Palette.named(paletteID) }

    private init() {
        paletteID = Palette.active.id
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: Self.modeKey) ?? "") ?? .system
        look = LiveTheme.look
        a11y = LiveTheme.a11y
    }

    func applyMode() { NSApp.appearance = mode.appearance }
}

/// Redraws its content when the palette changes: colours are resolved as views are built, so a new
/// palette needs fresh views. Scan results live in the stores and survive this.
struct Themed<Content: View>: View {
    @ObservedObject private var theme = ThemeStore.shared
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().id(theme.renderKey).tint(Theme.accent).modifier(AccessibleRoot())
    }
}

/// The accessibility choices that apply to a whole window: zoom, saturation, inverted colours,
/// focus rings and motion.
struct AccessibleRoot: ViewModifier {
    @ObservedObject private var theme = ThemeStore.shared
    func body(content: Content) -> some View {
        let a = theme.a11y
        let reduce = a.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        content
            .modifier(Zoom(scale: a.zoom))
            .saturation(a.saturation)
            .modifier(Invert(on: a.invert))
            .focusEffectDisabled(!a.showFocus)
            .transaction { t in if reduce { t.animation = nil; t.disablesAnimations = true } }
    }

    private struct Zoom: ViewModifier {
        let scale: Double
        func body(content: Content) -> some View {
            if scale == 1 { content } else {
                GeometryReader { geo in
                    content
                        .frame(width: geo.size.width / scale, height: geo.size.height / scale)
                        .scaleEffect(scale, anchor: .topLeading)
                }
            }
        }
    }
    private struct Invert: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View {
            if on { content.colorInvert().hueRotation(.degrees(180)) } else { content }
        }
    }
}
