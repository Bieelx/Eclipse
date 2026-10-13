import SwiftUI

/// Shared measurements and the Space-tinted palette. One place to tune the look.
enum Theme {
    /// Gap between the content panel and the window edges; also the sidebar's side margin.
    static let windowInset: CGFloat = 8
    static let panelRadius: CGFloat = 18
    static let rowHeight: CGFloat = 34
    static let rowRadius: CGFloat = 12
    static let controlSize: CGFloat = 30
    static let floatingMargin: CGFloat = 12

    /// The content panel follows the window's corner curve (inset-aware), never a guessed radius.
    /// At the default roundness and above the panel follows the window's own corner curve; below
    /// it, a fixed smaller radius.
    static func panelShape(_ roundness: CGFloat) -> ConcentricRectangle {
        let radius = panelRadius * roundness
        return ConcentricRectangle(corners: roundness >= 1 ? .concentric(minimum: .fixed(radius)) : .fixed(radius),
                                   isUniform: true)
    }

    /// Window backdrop from the "transparency" preference (0 = solid tint, 1 = mostly desktop).
    static func backdropTintOpacity(_ transparency: Double, dark: Bool) -> Double {
        dark ? 0.05 + 0.75 * (1 - transparency) : 0.02 + 0.45 * (1 - transparency)
    }
    static let tileHeight: CGFloat = 46
    static let tileRadius: CGFloat = 16

    /// Two-stop gradient behind the whole window, derived from the Space's hue or custom color.
    static func windowGradient(for space: Space, dark: Bool) -> LinearGradient {
        SpaceTheme(space: space).windowGradient(for: space, dark: dark)
    }

    static func windowGradient(hue: Double, dark: Bool) -> LinearGradient {
        let b = dark ? 0.0 : 0.25
        return LinearGradient(colors: [Color(hue: hue, saturation: 0.75, brightness: 0.55 + b),
                                       Color(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1),
                                             saturation: 0.6, brightness: 0.42 + b)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func accent(for space: Space) -> Color {
        SpaceTheme(space: space).accent
    }

    static func accent(_ hue: Double) -> Color { Color(hue: hue, saturation: 0.55, brightness: 0.9) }

    static func iconBackground(for space: Space) -> Color {
        SpaceTheme(space: space).iconBackground
    }

    static func dotsTint(for space: Space) -> Color {
        SpaceTheme(space: space).dotsTint
    }

    static func badgeForeground(for space: Space) -> Color {
        SpaceTheme(space: space).badgeForeground
    }

    static func swatchImage(color: NSColor, size: CGFloat = 12) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(ovalIn: insetRect)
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
        case .black: return "#121212"
        case .graphite: return "#3E3E42"
        case .blue: return "#0A84FF"
        case .indigo: return "#5E5CE6"
        case .purple: return "#BF5AF2"
        case .pink: return "#FF375F"
        case .red: return "#FF453A"
        case .orange: return "#FF9F0A"
        case .yellow: return "#FFD60A"
        case .green: return "#30D158"
        case .teal: return "#40C8E0"
        }
    }

    var color: Color { Color(hex: hex) }
    var nsColor: NSColor { NSColor(color) }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: Double
        switch clean.count {
        case 3:
            r = Double((int >> 8) * 17) / 255.0
            g = Double((int >> 4 & 0xF) * 17) / 255.0
            b = Double((int & 0xF) * 17) / 255.0
        case 6:
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        default:
            r = 0.5; g = 0.5; b = 0.5
        }
        self.init(red: r, green: g, blue: b)
    }

    func toHex() -> String {
        guard let nsColor = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int((nsColor.redComponent * 255).rounded())
        let g = Int((nsColor.greenComponent * 255).rounded())
        let b = Int((nsColor.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", min(255, max(0, r)), min(255, max(0, g)), min(255, max(0, b)))
    }
}

struct SpaceTheme {
    let accent: Color
    let dotsTint: Color
    let iconBackground: Color
    let badgeForeground: Color
    let isNearBlack: Bool

    init(space: Space) {
        let r, g, b: Double
        if let hex = space.color {
            let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            var int: UInt64 = 0
            Scanner(string: clean).scanHexInt64(&int)
            if clean.count == 6 {
                r = Double((int >> 16) & 0xFF) / 255.0
                g = Double((int >> 8) & 0xFF) / 255.0
                b = Double(int & 0xFF) / 255.0
            } else if clean.count == 3 {
                r = Double((int >> 8) * 17) / 255.0
                g = Double((int >> 4 & 0xF) * 17) / 255.0
                b = Double((int & 0xF) * 17) / 255.0
            } else {
                let ns = NSColor(calibratedHue: CGFloat(space.hue), saturation: 0.75, brightness: 0.75, alpha: 1.0)
                r = Double(ns.redComponent); g = Double(ns.greenComponent); b = Double(ns.blueComponent)
            }
        } else {
            let ns = NSColor(calibratedHue: CGFloat(space.hue), saturation: 0.75, brightness: 0.75, alpha: 1.0)
            r = Double(ns.redComponent); g = Double(ns.greenComponent); b = Double(ns.blueComponent)
        }

        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let nearBlack = r < 0.14 && g < 0.14 && b < 0.14
        let graphite = abs(r - g) < 0.08 && abs(g - b) < 0.08 && luminance >= 0.14 && luminance < 0.35
        let veryLight = luminance > 0.78
        isNearBlack = nearBlack

        if nearBlack {
            accent = Color(red: 0.90, green: 0.91, blue: 0.93)
            dotsTint = Color(white: 0.92)
            iconBackground = Color(red: 0.18, green: 0.18, blue: 0.20)
            badgeForeground = Color(red: 0.10, green: 0.10, blue: 0.12)
        } else if graphite {
            accent = Color(red: 0.84, green: 0.85, blue: 0.88)
            dotsTint = Color(white: 0.86)
            iconBackground = Color(red: 0.28, green: 0.28, blue: 0.30)
            badgeForeground = Color(red: 0.12, green: 0.12, blue: 0.14)
        } else if veryLight {
            accent = Color(red: max(0.15, r * 0.4), green: max(0.15, g * 0.4), blue: max(0.15, b * 0.4))
            dotsTint = Color(red: r, green: g, blue: b)
            iconBackground = Color(red: 0.35, green: 0.35, blue: 0.38)
            badgeForeground = .white
        } else if space.color != nil {
            accent = Color(red: r, green: g, blue: b)
            dotsTint = accent
            iconBackground = Color(red: max(0.15, r * 0.85), green: max(0.15, g * 0.85), blue: max(0.15, b * 0.85))
            badgeForeground = luminance > 0.6 ? .black : .white
        } else {
            accent = Color(hue: space.hue, saturation: 0.55, brightness: 0.9)
            dotsTint = accent
            iconBackground = Color(hue: space.hue, saturation: 0.55, brightness: 0.8)
            badgeForeground = .white
        }
    }

    func windowGradient(for space: Space, dark: Bool) -> LinearGradient {
        if isNearBlack {
            let start = dark ? Color(red: 0.085, green: 0.085, blue: 0.10) : Color(red: 0.24, green: 0.24, blue: 0.26)
            let end = dark ? Color(red: 0.02, green: 0.02, blue: 0.025) : Color(red: 0.12, green: 0.12, blue: 0.14)
            return LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        if let hex = space.color {
            let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            var int: UInt64 = 0
            Scanner(string: clean).scanHexInt64(&int)
            let r = Double((int >> 16) & 0xFF) / 255.0
            let g = Double((int >> 8) & 0xFF) / 255.0
            let b = Double(int & 0xFF) / 255.0
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b

            if abs(r - g) < 0.08 && abs(g - b) < 0.08 && luminance >= 0.14 && luminance < 0.35 {
                let start = dark ? Color(red: 0.20, green: 0.20, blue: 0.22) : Color(red: 0.38, green: 0.38, blue: 0.40)
                let end = dark ? Color(red: 0.09, green: 0.09, blue: 0.10) : Color(red: 0.24, green: 0.24, blue: 0.26)
                return LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
            }

            let nsColor = NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0)
            let h = Double(nsColor.hueComponent)
            let s = Double(nsColor.saturationComponent)
            let v = Double(nsColor.brightnessComponent)

            let boost = dark ? 0.0 : 0.25
            let start = Color(hue: h, saturation: min(1.0, max(0.4, s)), brightness: min(1.0, (v * 0.7) + boost))
            let end = Color(hue: (h + 0.09).truncatingRemainder(dividingBy: 1), saturation: min(1.0, max(0.35, s * 0.85)), brightness: min(1.0, (v * 0.55) + boost))
            return LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        let b = dark ? 0.0 : 0.25
        return LinearGradient(colors: [Color(hue: space.hue, saturation: 0.75, brightness: 0.55 + b),
                                       Color(hue: (space.hue + 0.09).truncatingRemainder(dividingBy: 1),
                                             saturation: 0.6, brightness: 0.42 + b)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// User-tunable look, edited in Settings › Appearance and read by every view through the environment.
enum AppearanceKey {
    static let roundness = "appearance.roundness"       // 0.5…1.6, multiplies corner radii; default 1
    static let transparency = "appearance.transparency" // 0…1; default 0.5
}

extension EnvironmentValues {
    @Entry var roundness: CGFloat = 1
}

/// Background helper view that never takes clicks; it only observes or reports.
final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Selected / hovered row: a lifted translucent plate with a hairline highlight, like light on glass.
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
            .fill(.white.opacity(selected ? (dark ? 0.16 : 0.55) : hovering ? (dark ? 0.07 : 0.25) : 0))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(selected ? (dark ? 0.22 : 0.7) : 0), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(selected ? 0.12 : 0), radius: 3, y: 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .animation(.snappy(duration: 0.2), value: selected)
    }
}

/// Round Liquid Glass control used in the sidebar's top and bottom bars.
struct GlassCircleButton: View {
    let symbol: String
    let label: String
    var tint: Color? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .opacity(isEnabled ? 0.9 : 0.35)
                .frame(width: Theme.controlSize, height: Theme.controlSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(isEnabled), in: .circle)
        .help(label)
        .accessibilityLabel(label)
    }
}
