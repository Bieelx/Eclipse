import SwiftUI

/// Shared measurements and the Space-tinted palette. One place to tune the look.
enum Theme {
    /// Short, critically damped motion shared by navigation and layout changes.
    static var motion: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(duration: 0.28, bounce: 0)
    }
    static let fade = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
    static let previewReveal = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.25)

    /// Sidebar side margin and content leading inset in focus mode.
    static let windowInset: CGFloat = 8
    static let panelRadius: CGFloat = 34
    static let rowHeight: CGFloat = 34
    static let rowRadius: CGFloat = 12
    static let controlSize: CGFloat = 34
    static let floatingMargin: CGFloat = 12
    /// NSTableView keeps ~this much padding at each row edge that SwiftUI can't remove; offset it so
    /// tab rows line up with the Essentials tiles and the bottom bar.
    static let listInsetCompensation: CGFloat = 6

    /// Continuous curves calibrated against Radian's 2× silhouette (visible extents ~32/40 pt).
    /// SwiftUI's continuous curve extends beyond the nominal corner radius.
    static let windowRadius: CGFloat = 28

    static func windowShape(_ roundness: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: windowRadius * roundness, style: .continuous)
    }

    static func panelShape(_ roundness: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: panelRadius * roundness, style: .continuous)
    }

    /// Window backdrop tint from the "transparency" preference (0 = solid tint, 1 = mostly desktop).
    /// Keep the wash light enough for the native backdrop's blur and ambient colour to remain visible.
    static func backdropTintOpacity(_ transparency: Double, dark: Bool, space: Space? = nil) -> Double {
        let tint = 1 - min(1, max(0, transparency))
        if let space, SpaceTheme(space: space).isNeutralDark { return 0.28 + 0.24 * tint }
        return dark ? 0.04 + 0.30 * tint : 0.02 + 0.24 * tint
    }

    /// Dark Spaces (black, graphite, deep colours) keep the sidebar in dark appearance so text stays
    /// legible even when macOS is in light mode.
    static func prefersDarkChrome(_ space: Space) -> Bool { SpaceTheme(space: space).prefersDarkChrome }

    static let tileHeight: CGFloat = 46
    static let tileRadius: CGFloat = 16

    /// Two-stop gradient behind the whole window, from the Space's colour (or hue when none is set).
    static func windowGradient(for space: Space, dark: Bool) -> LinearGradient {
        SpaceTheme(space: space).windowGradient(dark: dark)
    }

    static func accent(for space: Space) -> Color { SpaceTheme(space: space).accent }
    static func iconBackground(for space: Space) -> Color { SpaceTheme(space: space).iconBackground }
    static func dotsTint(for space: Space) -> Color { SpaceTheme(space: space).accent }
    static func badgeForeground(for space: Space) -> Color { SpaceTheme(space: space).badgeForeground }

    static func swatchImage(color: NSColor, size: CGFloat = 12) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            path.fill()
            if color.brightnessComponent < 0.2 {
                NSColor(white: 0.5, alpha: 0.8).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

enum SpaceColorPreset: String, CaseIterable, Identifiable {
    case black = "Black"
    case graphite = "Graphite"
    case blue = "Blue"
    case indigo = "Indigo"
    case purple = "Purple"
    case pink = "Pink"
    case red = "Red"
    case orange = "Orange"
    case yellow = "Yellow"
    case green = "Green"
    case teal = "Teal"

    var id: String { rawValue }

    var hex: String {
        switch self {
        case .black: "#121212"
        case .graphite: "#3E3E42"
        case .blue: "#0A84FF"
        case .indigo: "#5E5CE6"
        case .purple: "#BF5AF2"
        case .pink: "#FF375F"
        case .red: "#FF453A"
        case .orange: "#FF9F0A"
        case .yellow: "#FFD60A"
        case .green: "#30D158"
        case .teal: "#40C8E0"
        }
    }

    var color: Color { Color(hex: hex) }
    var nsColor: NSColor { NSColor(color) }
}

/// An sRGB colour with the few operations the theme needs. Stored Space colours are "#RRGGBB".
nonisolated struct RGB: Equatable {
    var r, g, b: Double

    init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }

    init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard let v = UInt64(clean, radix: 16) else { return nil }
        switch clean.count {
        case 6: self.init(r: Double(v >> 16 & 0xFF) / 255, g: Double(v >> 8 & 0xFF) / 255, b: Double(v & 0xFF) / 255)
        case 3: self.init(r: Double(v >> 8 & 0xF) / 15, g: Double(v >> 4 & 0xF) / 15, b: Double(v & 0xF) / 15)
        default: return nil
        }
    }

    /// The colour a hue-only Space (no stored colour) has always used.
    init(hue: Double) {
        let c = NSColor(hue: hue, saturation: 0.75, brightness: 0.75, alpha: 1).usingColorSpace(.sRGB)!
        self.init(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
    }

    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    var isNeutral: Bool { max(r, g, b) - min(r, g, b) < 0.08 }
    var hex: String { String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }

    var hsb: (h: Double, s: Double, b: Double) {
        let c = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        return (c.hueComponent, c.saturationComponent, c.brightnessComponent)
    }
}

extension Color {
    init(hex: String) {
        let c = RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b)
    }

    func toHex() -> String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        return RGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent).hex
    }
}

/// Every colour derived from one Space: chrome gradient, accent, icon fill and badge text.
struct SpaceTheme {
    enum Kind { case black, graphite, light, color }

    let base: RGB
    let kind: Kind

    init(space: Space) {
        base = space.color.flatMap(RGB.init(hex:)) ?? RGB(hue: space.hue)
        let l = base.luminance
        kind = l < 0.09 ? .black : base.isNeutral && l < 0.4 ? .graphite : l > 0.78 ? .light : .color
    }

    var isNeutralDark: Bool { kind == .black || kind == .graphite }
    var prefersDarkChrome: Bool { isNeutralDark || base.luminance < 0.2 }

    var accent: Color {
        switch kind {
        case .black: return Color(white: 0.92)
        case .graphite: return Color(white: 0.86)
        case .light:
            return Color(.sRGB, red: max(0.15, base.r * 0.45), green: max(0.15, base.g * 0.45), blue: max(0.15, base.b * 0.45))
        case .color:
            let (h, s, v) = base.hsb
            return Color(hue: h, saturation: min(s, 0.8) * 0.8, brightness: max(v, 0.88))
        }
    }

    var iconBackground: Color {
        switch kind {
        case .black: return Color(white: 0.22)
        case .graphite: return Color(white: 0.32)
        case .light: return Color(.sRGB, red: base.r * 0.55, green: base.g * 0.55, blue: base.b * 0.55)
        case .color:
            let (h, s, _) = base.hsb
            return Color(hue: h, saturation: min(s, 0.8) * 0.75, brightness: 0.78)
        }
    }

    /// Text on the accent (e.g. the Space badge): dark on the near-white accents, white otherwise.
    var badgeForeground: Color { kind == .black || kind == .graphite ? Color(white: 0.1) : .white }

    func windowGradient(dark: Bool) -> LinearGradient {
        let stops: [Color]
        switch kind {
        case .black:
            stops = [Color(white: 0.10), Color(white: 0.03)]
        case .graphite:
            stops = [Color(white: 0.24), Color(white: 0.11)]
        case .light, .color:
            let (h, s, v) = base.hsb
            let lift = dark ? 0.0 : 0.25
            stops = [Color(hue: h, saturation: min(1, max(0.4, s)), brightness: min(1, v * 0.72 + lift)),
                     Color(hue: (h + 0.09).truncatingRemainder(dividingBy: 1), saturation: min(1, max(0.35, s * 0.85)),
                           brightness: min(1, v * 0.56 + lift))]
        }
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

enum SidebarMaterial: String, CaseIterable, Identifiable {
    case liquid, frosted
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .liquid ? "Liquid Glass" : "Frosted Glass" }
}

/// User-tunable look, edited in Settings › Appearance and read by every view through the environment.
enum AppearanceKey {
    static let roundness = "appearance.roundness"       // 0.5…1.6, multiplies corner radii; default 1
    static let transparency = "appearance.transparency" // 0…1; default 0.5 (1 = clearest glass)
    static let material = "appearance.material"         // SidebarMaterial raw value; default liquid
}

extension EnvironmentValues {
    @Entry var roundness: CGFloat = 1
}

/// Samples windows and desktop behind this window rather than blurring the browser's own content.
/// AppKit supplies the frosted material and the Reduce Transparency accessibility fallback.
struct SidebarBackdrop: NSViewRepresentable {
    var material: SidebarMaterial
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        let dark = context.environment.colorScheme == .dark
        let contrast = context.environment.colorSchemeContrast == .increased
        let appearance: NSAppearance.Name = contrast
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua)
        view.appearance = NSAppearance(named: appearance)
        view.material = material == .liquid ? .sidebar : .windowBackground
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
    }
}

/// Background helper view that never takes clicks; it only observes or reports.
final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Content selection is quieter than the glass navigation controls above and below it.
struct RowPlate: View {
    let selected: Bool
    let hovering: Bool
    var radius: CGFloat? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.roundness) private var roundness

    var body: some View {
        let dark = scheme == .dark
        let radius = radius ?? Theme.rowRadius * roundness
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.white.opacity(selected ? (dark ? 0.14 : 0.50) : hovering ? (dark ? 0.07 : 0.25) : 0))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(selected ? (dark ? 0.12 : 0.48) : 0), lineWidth: 0.75)
            }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .animation(Theme.motion, value: selected)
    }
}

/// Round Liquid Glass control used in the sidebar's top and bottom bars.
extension View {
    /// The one hover every round sidebar control shares: the symbol brightens to full white with a
    /// faint glow and grows a touch. Controls may add a small motion of their own on top.
    func controlHover(_ hovering: Bool, base: Color = .primary) -> some View {
        modifier(ControlHover(hovering: hovering, base: base))
    }
}

private struct ControlHover: ViewModifier {
    let hovering: Bool
    let base: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Opacity, not a colour swap: a new colour counts as new content for `.symbolEffect(.replace)`,
        // which fades the symbol out and back in. Primary is already white in the dark.
        content
            .foregroundStyle(base)
            .opacity(hovering ? 1 : 0.8)
            .shadow(color: .white.opacity(hovering && scheme == .dark ? 0.45 : 0), radius: 3)
            .scaleEffect(hovering && !reduceMotion ? 1.08 : 1)
            .animation(reduceMotion ? Theme.fade : .spring(duration: 0.45, bounce: 0.2), value: hovering)
    }
}

/// A symbol in a round control's label, with the shared hover.
struct HoverSymbol: View {
    let symbol: String
    let size: CGFloat
    var tint: Color? = nil
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: symbol)
            .contentTransition(.symbolEffect(.replace))
            .controlHover(hovering && isEnabled, base: tint ?? .primary)
            .opacity(isEnabled ? 1 : 0.4)
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct GlassCircleButton: View {
    let symbol: String
    let label: String
    var tint: Color? = nil
    var size = Theme.controlSize
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HoverSymbol(symbol: symbol, size: size, tint: tint)
                .font(.system(size: size * 0.41, weight: .medium))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(isEnabled), in: .circle)
        .help(LocalizedStringKey(label))
        .accessibilityLabel(LocalizedStringKey(label))
    }
}
