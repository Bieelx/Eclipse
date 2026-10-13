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

    /// Two-stop gradient behind the whole window, derived from the Space's hue.
    static func windowGradient(hue: Double, dark: Bool) -> LinearGradient {
        let b = dark ? 0.0 : 0.25
        return LinearGradient(colors: [Color(hue: hue, saturation: 0.75, brightness: 0.55 + b),
                                       Color(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1),
                                             saturation: 0.6, brightness: 0.42 + b)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func accent(_ hue: Double) -> Color { Color(hue: hue, saturation: 0.55, brightness: 0.9) }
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
