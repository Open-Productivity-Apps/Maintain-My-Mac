import SwiftUI
import AppKit

// MARK: - Palette helpers

extension Theme {
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [brand, brand], startPoint: .top, endPoint: .bottom)
    }
    /// The faint top-to-bottom shading macOS uses on its icon tiles.
    static func tintGradient(_ c: Color) -> LinearGradient {
        LinearGradient(colors: [c.opacity(0.92), c], startPoint: .top, endPoint: .bottom)
    }

    /// An icon tile's colour, deepened until its white glyph reaches 3:1 contrast (WCAG's minimum
    /// for icons). Light tints such as yellow, grey or mint otherwise put a white glyph on a
    /// near-white tile.
    static func tileColor(_ c: Color) -> Color {
        guard var ns = NSColor(c).usingColorSpace(.sRGB) else { return c }
        func luminance(_ x: NSColor) -> CGFloat {
            func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(x.redComponent) + 0.7152 * lin(x.greenComponent) + 0.0722 * lin(x.blueComponent)
        }
        var steps = 0
        while (1.05 / (luminance(ns) + 0.05)) < 3, steps < 12,
              let darker = ns.blended(withFraction: 0.08, of: .black)?.usingColorSpace(.sRGB) {
            ns = darker; steps += 1
        }
        return Color(nsColor: ns)
    }
    static func surface(_ s: ColorScheme) -> Color { raised }
    static func surfaceElevated(_ s: ColorScheme) -> Color { raised }
    static func hairline(_ s: ColorScheme) -> Color { line }
}

// MARK: - Pointer

/// The pointing-hand cursor over anything clickable, as on the web. Off while disabled.
private struct HandCursor: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(active ? .link : nil)
        } else {
            content.onContinuousHover { phase in
                guard active else { return }
                switch phase {
                case .active: NSCursor.pointingHand.set()
                case .ended: NSCursor.arrow.set()
                }
            }
        }
    }
}

extension View {
    func handCursor(_ active: Bool = true) -> some View { modifier(HandCursor(active: active)) }
}

/// `.plain`, plus the hand cursor: for rows, cards and icons that act as buttons.
struct PlainHandButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .handCursor(enabled)
        }
    }
}

extension ButtonStyle where Self == PlainHandButtonStyle {
    static var plainHand: PlainHandButtonStyle { PlainHandButtonStyle() }
}

// MARK: - Buttons

/// Square buttons in monospaced capitals. Primary is filled with the palette's fill colour (red in
/// the Original palette), or system red for destructive work; secondary is a hairline outline that
/// fills faintly on hover.
struct CraftButtonStyle: ButtonStyle {
    enum Kind { case primary(Color?), secondary(destructive: Bool) }
    var kind: Kind
    /// A little larger than `.extraLarge`: the Scan buttons that start each module.
    var hero = false

    func makeBody(configuration: Configuration) -> some View {
        CraftButton(configuration: configuration, kind: kind, hero: hero)
    }

    private struct CraftButton: View {
        let configuration: Configuration
        let kind: Kind
        let hero: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var controlSize
        @State private var hover = false

        private var big: Bool { controlSize == .extraLarge }
        private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.radius, style: .continuous) }

        var body: some View {
            configuration.label
                .font(Theme.mono(hero ? 13.5 : big ? 12.5 : 11, weight: .semibold))
                .tracking(hero ? 1.4 : big ? 1.2 : 0.9)
                .textCase(.uppercase)
                .lineLimit(1)
                .padding(.horizontal, hero ? 30 : big ? 22 : 14)
                .frame(height: hero ? 52 : big ? 42 : 30)
                .foregroundStyle(foreground)
                .background(shape.fill(fill))
                .overlay {
                    // Frutiger Aero: a glossy highlight over the top half of filled buttons.
                    if LiveTheme.look == .frutiger, case .primary = kind {
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.45), Color.white.opacity(0.08), .clear],
                                                  startPoint: .top, endPoint: .center))
                    }
                }
                .overlay(shape.strokeBorder(border, lineWidth: 1))
                .contentShape(shape)
                .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
                .onHover { hover = $0 }
                .handCursor(enabled)
                .animation(.easeOut(duration: 0.12), value: hover)
        }

        private var foreground: Color {
            switch kind {
            case .primary(let tint): return tint == nil ? Theme.onFill : .white
            case .secondary(let destructive): return destructive ? Theme.pressureRed : Theme.ink
            }
        }
        private var fill: Color {
            switch kind {
            // A custom tint is deepened until white text on it is readable (green, orange, teal…).
            case .primary(let tint): return (tint.map(Theme.tileColor) ?? Theme.fill).opacity(hover && enabled ? 0.88 : 1)
            case .secondary: return Theme.ink.opacity(hover && enabled ? 0.07 : 0)
            }
        }
        private var border: Color {
            switch kind {
            case .primary: return .clear
            case .secondary: return hover && enabled ? Theme.ink.opacity(0.5) : Theme.lineStrong
            }
        }
    }
}

/// Primary action: filled with ink, or red when it removes things.
struct PillButton: View {
    let title: String
    var icon: String? = nil
    var tint: Color = Theme.accent
    var filled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title)
            }
            .fixedSize()
        }
        // The palette's fill, like every primary on the site; destructive work keeps system red.
        .buttonStyle(CraftButtonStyle(kind: filled ? .primary(tint == Theme.pressureRed ? tint : nil) : .secondary(destructive: false)))
    }
}

/// Secondary action.
struct GhostButton: View {
    let title: String
    var icon: String? = nil
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title)
            }
            .fixedSize()
        }
        .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: role == .destructive)))
    }
}

/// "Select All" that turns into "Deselect All" once everything is selected.
struct SelectAllButton: View {
    let allSelected: Bool
    var isEmpty: Bool = false
    let set: (Bool) -> Void
    var body: some View {
        GhostButton(title: allSelected ? "Deselect All" : "Select All",
                    icon: allSelected ? "square" : "checkmark.square") { set(!allSelected) }
            .disabled(isEmpty)
    }
}

/// "Select all" at the top of a module's left-hand list. The box shows a dash when only some
/// items are ticked; clicking it ticks everything, or clears everything once all are ticked.
struct SelectAllHeader: View {
    let selected: Int
    let total: Int
    var note: String? = nil
    let set: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            NativeCheckbox(value: total > 0 && selected == total ? .on : selected > 0 ? .mixed : .off) { set(selected < total) }
                .fixedSize()
                .disabled(total == 0)
            Text("SELECT ALL").font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text((note ?? "\(selected) of \(total) selected").uppercased())
                .font(Theme.mono(10, weight: .medium)).tracking(0.8).foregroundStyle(Theme.faint).lineLimit(1)
        }
        .padding(.horizontal, 16).frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

/// Small square icon button for rows and headers.
struct IconButton: View {
    let icon: String
    var help: String = ""
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(hover ? .primary : .secondary)
                .background(Rectangle().fill(Theme.ink.opacity(hover ? 0.07 : 0)))
                .overlay(Rectangle().strokeBorder(hover ? Theme.lineStrong : Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .onHover { hover = $0 }
        .help(help)
    }
}

// MARK: - Toggle & checkbox

/// A native switch.
struct DSToggle: View {
    @Binding var isOn: Bool
    var enabled: Bool = true
    var tint: Color = Theme.accent
    var body: some View {
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(tint)
            .disabled(!enabled)
    }
}

/// A native checkbox.
struct DSCheck: View {
    let isOn: Bool
    var tint: Color = Theme.accent
    let toggle: () -> Void
    var body: some View {
        NativeCheckbox(value: isOn ? .on : .off, action: toggle)
    }
}

/// AppKit's checkbox, which can also show the mixed (–) state SwiftUI's Toggle can't.
struct NativeCheckbox: NSViewRepresentable {
    enum Value { case on, off, mixed }
    var value: Value
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: "", target: context.coordinator, action: #selector(Coordinator.clicked))
        button.imagePosition = .imageOnly
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.allowsMixedState = value == .mixed
        button.state = value == .on ? .on : value == .mixed ? .mixed : .off
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }
}

// MARK: - Segmented control

/// A row of square tabs in monospaced capitals inside one hairline; the selected tab takes the fill.
struct Segmented<T: Hashable>: View {
    struct Item: Identifiable { let value: T; let title: String; var icon: String? = nil; var id: T { value } }
    let items: [Item]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let on = item.value == selection
                Button { selection = item.value } label: {
                    Text(item.title)
                        .font(Theme.mono(11, weight: .semibold)).tracking(0.9).textCase(.uppercase)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 26)
                        .foregroundStyle(on ? Theme.onFill : Color.secondary)
                        .background(Rectangle().fill(on ? Theme.fill : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plainHand)
                if i < items.count - 1 { Rectangle().fill(Theme.line).frame(width: 1, height: 26) }
            }
        }
        .padding(3)
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
        .fixedSize()
    }
}

// MARK: - Meter bar

struct MeterBar: View {
    var fraction: Double
    var tint: Color
    var height: CGFloat = 7
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.freeColor)
                Rectangle().fill(tint)
                    .frame(width: max(height, geo.size.width * max(0, min(1, fraction))))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Hover row

struct HoverRow<Content: View>: View {
    var selected: Bool = false
    @ViewBuilder var content: Content
    @State private var hover = false
    var body: some View {
        content
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(
                Rectangle().fill(selected ? Theme.accent.opacity(0.14) : Color.primary.opacity(hover ? 0.045 : 0))
            )
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

// MARK: - Unified toast (one notification surface for the whole app)

struct ToastView: View {
    @Binding var toast: Toast?

    var body: some View {
        Group {
            if let current = toast {
                HStack(spacing: 11) {
                    Image(systemName: icon(current.kind))
                        .foregroundStyle(color(current.kind)).font(.system(size: 15, weight: .semibold))
                    Text(current.message).font(.system(size: 13, weight: .medium)).lineLimit(2)
                    Spacer(minLength: 8)
                    Button { withAnimation { toast = nil } } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    }.buttonStyle(.plainHand)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: 480)
                .background(.regularMaterial, in: Rectangle())
                .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: current.id) {
                    try? await Task.sleep(nanoseconds: 3_600_000_000)
                    withAnimation { toast = nil }
                }
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: toast)
    }

    private func color(_ k: Toast.Kind) -> Color {
        switch k {
        case .success: return Theme.pressureGreen
        case .info: return Theme.accent
        case .warning: return Theme.cachesColor
        case .error: return Theme.pressureRed
        }
    }
    private func icon(_ k: Toast.Kind) -> String {
        switch k {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

// MARK: - Hover info chip (shows an explanatory popover on hover)

struct HoverInfo<Popover: View>: View {
    @State private var show = false
    var icon = "questionmark.circle"
    var width: CGFloat = 280
    @ViewBuilder var popover: Popover
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.faint)
            .onHover { show = $0 }
            .popover(isPresented: $show, arrowEdge: .top) {
                popover.padding(16).frame(width: width)
            }
    }
}

// MARK: - Visual effect

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = blending; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material; v.blendingMode = blending
    }
}

// MARK: - Flow layout

/// Lays its views out left to right, wrapping onto a new line when the next one doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
