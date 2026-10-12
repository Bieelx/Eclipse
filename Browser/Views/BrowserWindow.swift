import SwiftUI
import WebKit

struct BrowserWindow: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebarWidth") private var sidebarWidth = 268.0
    @State private var peeking = false

    var body: some View {
        HStack(spacing: 0) {
            if store.isSidebarVisible {
                Sidebar()
                    .frame(width: sidebarWidth)
                    .overlay(alignment: .trailing) { ResizeHandle(width: $sidebarWidth) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            ContentPanel()
                .padding(.vertical, Theme.windowInset)
                .padding(.trailing, Theme.windowInset)
                .padding(.leading, store.isSidebarVisible ? 6 : Theme.windowInset)
        }
        .overlay(alignment: .leading) {
            // Focus mode: touching the left edge slides the sidebar in over the page, like Arc.
            if !store.isSidebarVisible {
                if peeking {
                    Sidebar(floating: true)
                        .frame(width: sidebarWidth)
                        .background {
                            ZStack {
                                Rectangle().fill(.regularMaterial)
                                Theme.windowGradient(hue: store.activeSpace.hue, dark: scheme == .dark).opacity(0.35)
                            }
                            .clipShape(Theme.panelShape)
                            .shadow(color: .black.opacity(0.3), radius: 18, x: 4)
                        }
                        .padding(Theme.windowInset)
                        .onHover { if !$0 { peeking = false } }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    Color.clear.frame(width: 6).contentShape(Rectangle())
                        .onHover { if $0 { peeking = true } }
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: peeking)
        .onChange(of: store.isSidebarVisible) { peeking = false }
        .overlay(alignment: .top) {
            // Focus mode: the command field floats over the page instead of living in the sidebar.
            if !store.isSidebarVisible && store.commandMode != nil {
                CommandField(floating: true)
                    .frame(width: 560)
                    .padding(.top, 72)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: store.commandMode != nil)
        .background(TrafficLights(hidden: !store.isSidebarVisible) { frame in
            if store.windowControls != frame { store.windowControls = frame }
        })
        .containerBackground(for: .window) {
            // Frosted window with the Space's gradient washed over it; the hue animates on Space switch.
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Theme.windowGradient(hue: store.activeSpace.hue, dark: scheme == .dark)
                    .opacity(scheme == .dark ? 0.6 : 0.35)
            }
            .animation(.easeInOut(duration: 0.4), value: store.activeSpace.hue)
        }
        .ignoresSafeArea()
    }
}

struct ContentPanel: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        ZStack(alignment: .top) {
            if let tab = store.selectedTab, tab.url != nil || tab.isLoaded {
                WebViewHost(tab: tab, configuration: store.activeSpace.configuration, delegate: store.delegate,
                            takeFocus: store.commandMode == nil)
                LoadingBar(tab: tab, hue: store.activeSpace.hue)
            } else {
                StartPage()
            }
        }
        .clipShape(Theme.panelShape)
        // Shadow on a static shape, not on the hosted web view, so page scrolling never re-renders it.
        .background {
            Theme.panelShape.fill(.background)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        }
        .overlay {
            Theme.panelShape.stroke(.white.opacity(0.08), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}

/// Hosts whichever tab's WKWebView is current; swapping subviews keeps every tab's page alive.
struct WebViewHost: NSViewRepresentable {
    let tab: BrowserTab
    let configuration: WKWebViewConfiguration
    let delegate: WebViewDelegate
    let takeFocus: Bool

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        let webView = tab.loadedWebView(configuration: configuration, delegate: delegate)
        guard container.subviews.first !== webView else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        // A newly shown page gets the keyboard, unless the command field is taking it.
        if takeFocus { DispatchQueue.main.async { webView.window?.makeFirstResponder(webView) } }
    }
}

struct LoadingBar: View {
    let tab: BrowserTab
    let hue: Double

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Color(hue: hue, saturation: 0.7, brightness: 0.95))
                .frame(width: geo.size.width * max(0.08, tab.progress), height: 2.5)
                .opacity(tab.isLoading ? 1 : 0)
                .animation(.easeOut(duration: 0.25), value: tab.progress)
                .animation(.easeOut(duration: 0.4), value: tab.isLoading)
        }
        .frame(height: 2.5)
        .allowsHitTesting(false)
    }
}

/// Blank tab: a single glass search field in the middle of the page.
struct StartPage: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    @State private var text = ""

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search or type a URL", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($focused)
                .onSubmit { store.submit(text) }
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .frame(maxWidth: 560)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 40)
        .offset(y: -40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Faint echo of the Space colour so the empty page doesn't read as a dead grey slab.
            RadialGradient(colors: [Theme.accent(store.activeSpace.hue).opacity(scheme == .dark ? 0.10 : 0.12), .clear],
                           center: .center, startRadius: 0, endRadius: 520)
        }
        .onAppear { focused = store.commandMode == nil }
        .onChange(of: store.startPageFocusRequest) { focused = true }
        .onChange(of: store.selectedTab?.id) { text = ""; focused = store.commandMode == nil }
    }
}

struct ResizeHandle: View {
    @Binding var width: Double
    @State private var start: Double?

    var body: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = start ?? width
                        start = base
                        width = min(420, max(180, base + value.translation.width))
                    }
                    .onEnded { _ in start = nil }
            )
            .offset(x: 4)
    }
}

/// Hides the window's traffic lights in focus mode, and reports where the system put them so
/// the sidebar can align its margins and top row to them instead of guessing.
struct TrafficLights: NSViewRepresentable {
    let hidden: Bool
    let report: (CGRect) -> Void

    func makeNSView(context: Context) -> NSView { PassthroughView() }

    func updateNSView(_ view: NSView, context: Context) {
        let hidden = hidden, report = report
        // The view has no window during its first update pass.
        DispatchQueue.main.async {
            guard let window = view.window, let content = window.contentView else { return }
            if window.toolbar == nil {
                // An empty unified toolbar gives the window macOS 26's native chrome metrics: taller
                // title area, traffic lights inset like Finder/Safari, larger concentric corners.
                let toolbar = NSToolbar(identifier: "browser")
                window.toolbar = toolbar
                window.toolbarStyle = .unified
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
            }
            var cluster = CGRect.null
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.isHidden = hidden
                cluster = cluster.union(content.convert(button.bounds, from: button))
            }
            guard !cluster.isNull else { return }
            if !content.isFlipped { cluster.origin.y = content.bounds.height - cluster.maxY }
            report(cluster.integral)
        }
    }
}
