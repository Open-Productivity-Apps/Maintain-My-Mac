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

    static let all: [Palette] = [original] + mybi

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
    /// A token of the active palette, resolved for light or dark each time it draws.
    static func palette(_ key: KeyPath<Palette.Tokens, NSColor>) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            Palette.active.tokens(dark: appearance.isDark)[keyPath: key]
        })
    }
}

/// The person's theme: light, dark or the system's, and the colour palette. Both are remembered.
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    nonisolated static let paletteKey = "palette"
    nonisolated static let modeKey = "appearance"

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

    var palette: Palette { Palette.named(paletteID) }

    private init() {
        paletteID = Palette.active.id
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: Self.modeKey) ?? "") ?? .system
    }

    func applyMode() { NSApp.appearance = mode.appearance }
}

/// Redraws its content when the palette changes: colours are resolved as views are built, so a new
/// palette needs fresh views. Scan results live in the stores and survive this.
struct Themed<Content: View>: View {
    @ObservedObject private var theme = ThemeStore.shared
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().id(theme.paletteID).tint(Theme.accent)
    }
}
