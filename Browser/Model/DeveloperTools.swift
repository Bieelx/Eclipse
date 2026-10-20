import AppKit
import WebKit

/// Uses Apple's complete inspector UI. Local presentation is private WebKit API: every selector
/// is checked at runtime, and unsupported systems keep Safari's public inspection path available.
enum DeveloperTools {
    enum Action: String { case toggle, console, sources, selectElement }
    private static let inspectedViews = NSHashTable<WKWebView>.weakObjects()

    /// Detached inspector windows have no SwiftUI scene value. Route their commands back to their
    /// own page, including private windows, instead of the main window's selected tab.
    static func target(for tab: BrowserTab?) -> WKWebView? {
        inspectedViews.allObjects.first { view in
            view.window !== NSApp.keyWindow && flag("isFront", on: inspector(for: view))
        } ?? tab?.webView
    }

    static func perform(_ action: Action, tab: BrowserTab?) {
        guard let view = target(for: tab) else { return }
        guard run(action, on: view) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Web Inspector Unavailable")
            alert.informativeText = String(localized: "This macOS version cannot open the inspector here. Enable Allow Web Inspector in Settings, then inspect this page from Safari’s Develop menu.")
            alert.addButton(withTitle: String(localized: "OK"))
            if let window = view.window, window.attachedSheet == nil { alert.beginSheetModal(for: window) }
            return
        }
    }

    @discardableResult
    static func run(_ action: Action, on view: WKWebView) -> Bool {
        guard let inspector = inspector(for: view) else { return false }
        _ = windowStyler
        let selector: String
        switch action {
        case .toggle: selector = flag("isVisible", on: inspector) ? "close" : "show"
        case .console: selector = "showConsole"
        case .sources: selector = "showResources"
        case .selectElement: selector = "toggleElementSelection"
        }
        guard inspector.responds(to: NSSelectorFromString(selector)) else { return false }
        // Only the page explicitly opened in developer tools becomes inspectable.
        if selector != "close" {
            view.isInspectable = true
            let preferences = view.configuration.preferences
            if preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) {
                preferences.setValue(true, forKey: "developerExtrasEnabled")
            }
        }
        inspectedViews.add(view)
        inspector.perform(NSSelectorFromString(selector))
        return true
    }

    static func close(_ view: WKWebView) {
        if let inspector = inspector(for: view), flag("isVisible", on: inspector),
           inspector.responds(to: NSSelectorFromString("close")) {
            inspector.perform(NSSelectorFromString("close"))
        }
        inspectedViews.remove(view)
    }

    static func inspector(for view: WKWebView) -> NSObject? {
        let selector = NSSelectorFromString("_inspector")
        guard view.responds(to: selector) else { return nil }
        return view.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    static func flag(_ name: String, on inspector: NSObject?) -> Bool {
        guard let inspector, inspector.responds(to: NSSelectorFromString(name)) else { return false }
        return inspector.value(forKey: name) as? Bool ?? false
    }
}

/// Hosts a tab's web view. WebKit docks its inspector in here beside the page; this restyles it as
/// a rounded card floating just over the page's edge. The card keeps WebKit's size along the
/// docking axis (WebKit reads it back as the docked height/width, so shrinking it would drift).
final class PageHost: NSView {
    static let inset: CGFloat = 6
    private weak var inspector: NSView?
    private let cardShadow = NSView()
    private var observer: NSObjectProtocol?

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard Self.isInspector(subview), subview !== inspector else { return }
        inspector = subview
        DeveloperTools.styleCard(subview)
        subview.postsFrameChangedNotifications = true
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: subview,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.placeCard() }
        }
        cardShadow.wantsLayer = true
        cardShadow.layer?.cornerRadius = DeveloperTools.cardRadius
        cardShadow.layer?.cornerCurve = .continuous
        cardShadow.layer?.backgroundColor = NSColor.black.cgColor
        cardShadow.layer?.shadowOpacity = 0.18
        cardShadow.layer?.shadowRadius = 10
        cardShadow.layer?.shadowOffset = CGSize(width: 0, height: -2)
        // WebKit inserts the inspector below the page; the card overlaps the page, so it goes on top.
        DispatchQueue.main.async { [weak self] in self?.placeCard() }
    }

    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        guard subview === inspector else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        cardShadow.removeFromSuperview()
    }

    private static func isInspector(_ view: NSView) -> Bool {
        view is WKWebView && NSStringFromClass(type(of: view)).contains("Inspector")
    }

    /// WebKit lays out flush frames: full width at the bottom, or full height at a side. Only those
    /// are inset; frames already inset (and later moved by autoresizing) stay as they are.
    private func placeCard() {
        guard let inspector, inspector.superview === self else { return }
        let i = Self.inset
        var frame = inspector.frame
        if frame.minX == 0, frame.width >= bounds.width - 0.5 {
            frame = NSRect(x: i, y: frame.minY + i, width: frame.width - 2 * i, height: frame.height)
        } else if frame.minY == 0, frame.height >= bounds.height - 0.5 {
            frame = NSRect(x: frame.minX + (frame.minX > 0 ? -i : i), y: i, width: frame.width, height: frame.height - 2 * i)
        }
        if frame != inspector.frame { inspector.frame = frame }
        if subviews.last !== inspector {
            if cardShadow.superview !== self { addSubview(cardShadow) }
            sortSubviews({ a, b, _ in
                func rank(_ v: NSView) -> Int { PageHost.isInspector(v) ? 2 : v.layer?.shadowOpacity ?? 0 > 0 ? 1 : 0 }
                return rank(a) < rank(b) ? .orderedAscending : rank(a) > rank(b) ? .orderedDescending : .orderedSame
            }, context: nil)
        }
        cardShadow.frame = frame
        cardShadow.autoresizingMask = inspector.autoresizingMask
    }
}

extension DeveloperTools {
    static let cardRadius: CGFloat = 12

    static func styleCard(_ view: NSView) {
        view.wantsLayer = true
        view.layer?.cornerRadius = cardRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.1).cgColor
    }

    /// Detached, the same card sits on a frosted window, like the browser window itself.
    static let windowStyler: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
    ) { note in
        guard let window = note.object as? NSWindow,
              NSStringFromClass(type(of: window)).contains("Inspector") else { return }
        nonisolated(unsafe) let inspectorWindow = window // posted on the main queue
        MainActor.assumeIsolated { styleWindow(inspectorWindow) }
    }

    static func styleWindow(_ window: NSWindow) {
        guard let content = window.contentView,
              !content.subviews.contains(where: { $0 is NSVisualEffectView }),
              let inspector = content.subviews.first(where: { $0 is WKWebView }) else { return }
        let glass = NSVisualEffectView(frame: content.bounds)
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .followsWindowActiveState
        glass.autoresizingMask = [.width, .height]
        content.addSubview(glass, positioned: .below, relativeTo: nil)
        let inset: CGFloat = 8
        let top = window.frame.height - window.contentLayoutRect.height
        inspector.frame = NSRect(x: inset, y: inset, width: content.bounds.width - 2 * inset,
                                 height: content.bounds.height - inset - top)
        inspector.autoresizingMask = [.width, .height]
        styleCard(inspector)
        window.titleVisibility = .visible
    }
}
