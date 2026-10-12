import SwiftUI

/// Shared measurements and the Space-tinted palette. One place to tune the look.
enum Theme {
    /// Gap between the content panel and the window edges / sidebar.
    static let windowInset: CGFloat = 10
    /// Fallback radius only; the panel is concentric with the window's own corners.
    static let panelRadius: CGFloat = 14
    static let rowHeight: CGFloat = 32
    static let rowRadius: CGFloat = 10
    static let controlSize: CGFloat = 30
    static let floatingMargin: CGFloat = 12

    /// Sidebar margin: content lines up with the close button, as in Finder and Safari.
    static func margin(_ controls: CGRect) -> CGFloat { min(22, max(12, controls.minX)) }

    /// The content panel follows the window's corner curve (inset-aware), never a guessed radius.
    static let panelShape = ConcentricRectangle(corners: .concentric(minimum: .fixed(12)), isUniform: true)
    static let tileHeight: CGFloat = 46
    static let tileRadius: CGFloat = 12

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

/// Background helper view that never takes clicks; it only observes or reports.
final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Selected / hovered row: a lifted translucent plate with a hairline highlight, like light on glass.
struct RowPlate: View {
    let selected: Bool
    let hovering: Bool
    var radius: CGFloat = Theme.rowRadius
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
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
