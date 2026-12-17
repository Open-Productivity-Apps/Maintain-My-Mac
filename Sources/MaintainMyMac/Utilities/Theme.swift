import SwiftUI
import AppKit

/// Design tokens.
///
/// The look follows getartcraft.com inside a native macOS window: square panels on a near-black
/// (or warm off-white) canvas, divided by hairlines; wide grotesk headlines with one word in the
/// accent; monospaced capitals for labels and buttons. Surfaces, lines, text and the accent come
/// from the chosen `Palette` (Settings › Themes); anything that carries meaning, like the disk meter
/// or memory pressure, uses a macOS system colour.
enum Theme {
    // MARK: Surfaces

    /// Window background.
    static let canvas = Color.palette(\.canvas)
    /// Cards and panels that sit on the canvas.
    static let raised = Color.palette(\.raised)
    /// Wells, tracks and inset areas.
    static let sunken = Color.palette(\.sunken)
    /// 1-pt separators and panel edges.
    static let line = Color.palette(\.line)
    static let lineStrong = Color.palette(\.lineStrong)
    /// Text colour.
    static let ink = Color.palette(\.ink)
    /// Quiet text (captions, labels, hints). macOS's tertiary grey is too pale on a light
    /// background to read, so this stays at a readable contrast; higher with Increase contrast.
    static var faint: Color { ink.opacity(LiveTheme.a11y.contrast ? 0.78 : 0.6) }
    /// Primary buttons and selections (the selected page, the selected tab), and the text on them.
    static let fill = Color.palette(\.fill)
    static let onFill = Color.palette(\.onFill)

    // MARK: Type

    /// Headlines: SF Pro's expanded width, bold, for large headings only. Below 26 pt the wide
    /// face looks coarse and spread out, so smaller titles use the standard width, semibold.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        if LiveTheme.a11y.typeface == "rounded" { return .system(size: size, weight: weight, design: .rounded) }
        return size >= 26 ? .system(size: size, weight: weight).width(.expanded)
                          : .system(size: size, weight: weight == .bold ? .semibold : weight)
    }
    /// Labels, buttons, numbers in the margins. Accessibility can swap the monospaced face for the
    /// plain or rounded one, which some people find easier to read.
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        switch LiveTheme.a11y.typeface {
        case "plain": return .system(size: size + 0.5, weight: weight)
        case "rounded": return .system(size: size + 0.5, weight: weight, design: .rounded)
        default: return .system(size: size, weight: weight, design: .monospaced)
        }
    }

    /// Corner radius of the current look: square for Modern, rounded for Classic and Frutiger Aero.
    static var radius: CGFloat { LiveTheme.look.radius }

    // MARK: Meaning

    static let accent = Color.palette(\.accent)
    /// The app's own blue, for its icon mark and the disk meter, whatever the palette.
    static let brand = Color(nsColor: .systemBlue)
    static let accent2 = Color(nsColor: .systemIndigo)

    // Module and storage-category colours (the same family System Settings uses for its icons).
    static let appsColor = Color(nsColor: .systemBlue)
    static let documentsColor = Color(nsColor: .systemGreen)
    static let systemColor = Color(nsColor: .systemGray)
    static let cachesColor = Color(nsColor: .systemOrange)
    static let downloadsColor = Color(nsColor: .systemPurple)
    static let trashColor = Color(nsColor: .systemRed)
    static let developerColor = Color(nsColor: .systemTeal)
    static let mediaColor = Color(nsColor: .systemPink)
    static let otherColor = Color(nsColor: .systemGray).opacity(0.55)
    static let freeColor = Color(light: 0x101014, dark: 0xF2F1EE, lightAlpha: 0.08, darkAlpha: 0.08)

    // Status. With colour-blind correction on, these become Okabe-Ito's colour-blind-safe set
    // (bluish green, orange, vermilion), which stay apart for protan, deutan and tritan vision.
    static let pressureGreen = status(.systemGreen, safe: 0x009E73)
    static let pressureYellow = status(.systemYellow, safe: 0xE69F00)
    static let pressureRed = status(.systemRed, safe: 0xD55E00)

    private static func status(_ normal: NSColor, safe: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { _ in
            guard LiveTheme.a11y.cvd != nil else { return normal }
            return .hex(safe)
        })
    }

    static func cardBackground(_ scheme: ColorScheme) -> Color { raised }
}

extension Color {
    /// A colour that resolves per appearance, from 0xRRGGBB values.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]) == .darkAqua
                || appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]) == .vibrantDark
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

/// A flat panel: raised fill and a hairline edge.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    var cornerRadius: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(cornerRadius: cornerRadius))
    }
}

/// Raised fill plus hairline. Square: the corner radius is kept only so older callers compile.
struct Panel: ViewModifier {
    var cornerRadius: CGFloat = 0
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        content
            .background(shape.fill(LiveTheme.look == .frutiger ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Theme.raised)))
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 1))
    }
}

/// Kept for callers written against the earlier name.
struct GlassCard: ViewModifier {
    let cornerRadius: CGFloat
    let scheme: ColorScheme
    func body(content: Content) -> some View { content.modifier(Panel(cornerRadius: cornerRadius)) }
}

/// The window canvas: plain for Modern and Classic; for Frutiger Aero a sky gradient with soft
/// glossy bubbles, after the site's Frutiger Aero theme.
struct AppBackground: View {
    var body: some View {
        if LiveTheme.look == .frutiger {
            ZStack {
                LinearGradient(colors: [Theme.canvas, Theme.accent.opacity(0.18), Theme.canvas],
                               startPoint: .top, endPoint: .bottom)
                GeometryReader { geo in
                    ForEach(0..<7, id: \.self) { i in
                        let d = CGFloat([180, 90, 140, 60, 220, 110, 70][i])
                        Circle()
                            .fill(RadialGradient(colors: [Color.white.opacity(0.35), Theme.accent.opacity(0.10), .clear],
                                                 center: .init(x: 0.35, y: 0.3), startRadius: 2, endRadius: d * 0.6))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                            .frame(width: d, height: d)
                            .position(x: geo.size.width * [0.08, 0.3, 0.62, 0.85, 0.95, 0.45, 0.18][i],
                                      y: geo.size.height * [0.85, 0.15, 0.78, 0.3, 0.92, 0.5, 0.4][i])
                    }
                }
            }
            .ignoresSafeArea()
        } else {
            Theme.canvas.ignoresSafeArea()
        }
    }
}

/// Small monospaced label above a section or card, e.g. "02 / PROTECTION".
struct Eyebrow: View {
    var number: Int? = nil
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            if let number {
                Text(String(format: "%02d", number)).foregroundStyle(Theme.faint)
                Text("/").foregroundStyle(.quaternary)
            }
            Text(text.uppercased()).foregroundStyle(.secondary)
        }
        .font(Theme.mono(10.5))
        .tracking(1)
        .lineLimit(1)
    }
}

/// A section's top rule: "02 / THE LINEUP" on the left, a quiet label on the right.
struct SectionRule: View {
    var number: Int? = nil
    let text: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Eyebrow(number: number, text: text)
            Spacer()
            if let trailing {
                Text(trailing.uppercased()).font(Theme.mono(10.5)).tracking(1).foregroundStyle(Theme.faint).lineLimit(1)
            }
        }
    }
}

/// A wide headline whose last words take the accent: "Here's what can be *improved*".
struct Headline: View {
    let text: String
    var accent: String = ""
    var size: CGFloat = 30
    var alignment: TextAlignment = .leading
    var body: some View {
        (Text(text) + Text(accent.isEmpty ? "" : (text.isEmpty ? "" : " ") + accent).foregroundStyle(Theme.accent))
            .font(Theme.display(size))
            .tracking(-0.02 * size)
            .multilineTextAlignment(alignment)
    }
}

/// A square of colour with a two-digit number, as on the cells of a lineup.
struct NumberBadge: View {
    let number: Int
    var tint: Color = Theme.accent
    var body: some View {
        Text(String(format: "%02d", number))
            .font(Theme.mono(10.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5).frame(height: 18)
            .background(Rectangle().fill(tint))
    }
}

/// An SF Symbol in a small hairline square, as on a list of principles.
struct IconBox: View {
    let icon: String
    var tint: Color = Theme.accent
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3).fontWeight(.semibold)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
