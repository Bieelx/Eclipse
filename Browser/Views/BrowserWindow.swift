import SwiftUI
import WebKit

struct BrowserWindow: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebarWidth") private var sidebarWidth = 268.0
    @AppStorage(AppearanceKey.roundness) private var roundness = 1.0
    @AppStorage(AppearanceKey.transparency) private var transparency = 0.5
    @State private var peeking = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        // Chrome (sidebar, backdrop, floating field) follows the Space: dark Spaces stay dark in light mode.
        let chrome: ColorScheme = Theme.prefersDarkChrome(store.activeSpace) ? .dark : scheme
        HStack(spacing: 0) {
            if store.isSidebarVisible {
                Sidebar()
                    .environment(\.colorScheme, chrome)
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
                                Theme.windowGradient(for: store.activeSpace, dark: chrome == .dark)
                                    .opacity(Theme.backdropTintOpacity(transparency, dark: chrome == .dark, space: store.activeSpace))
                            }
                            .clipShape(Theme.panelShape(roundness))
                            .shadow(color: .black.opacity(0.3), radius: 18, x: 4)
                        }
                        .padding(Theme.windowInset)
                        .environment(\.colorScheme, chrome)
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
                    .environment(\.colorScheme, chrome)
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
                Rectangle().fill(transparency >= 0.4 ? .ultraThinMaterial : transparency >= 0.2 ? .thinMaterial : .regularMaterial)
                Theme.windowGradient(for: store.activeSpace, dark: chrome == .dark)
                    .opacity(Theme.backdropTintOpacity(transparency, dark: chrome == .dark, space: store.activeSpace))
            }
            .environment(\.colorScheme, chrome)
            .animation(.easeInOut(duration: 0.4), value: store.activeSpace.themeKey)
        }
        .ignoresSafeArea()
        .environment(\.roundness, roundness)
        .onAppear { SidebarActions.openSettingsAction = openSettings }
    }
}

struct ContentPanel: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.roundness) private var roundness

    var body: some View {
        let tab = store.selectedTab
        let showsPage = tab.map { ($0.url != nil || $0.isLoaded) && !$0.isPoppedOut } ?? false
        // Calls and playing media in other tabs stay attached (behind the page) so WebKit keeps them
        // running at full speed instead of throttling them as hidden.
        let live = store.spaces.flatMap(\.allTabs).filter { $0.keepsAlive && !$0.isPoppedOut && $0.id != tab?.id }
        ZStack(alignment: .top) {
            WebViewHost(tab: showsPage ? tab : nil, live: live, configuration: store.activeSpace.configuration,
                        delegate: store.delegate, takeFocus: store.commandMode == nil)
            if showsPage, let tab {
                LoadingBar(tab: tab, space: store.activeSpace)
            } else if let tab, tab.isPoppedOut {
                PoppedOutPlaceholder(tab: tab)
            } else {
                StartPage()
            }
        }
        .clipShape(Theme.panelShape(roundness))
        // Shadow on a static shape, not on the hosted web view, so page scrolling never re-renders it.
        .background {
            Theme.panelShape(roundness).fill(.background)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        }
        .overlay {
            Theme.panelShape(roundness).stroke(.white.opacity(0.08), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}

/// Hosts the selected tab's WKWebView on top, plus any kept-alive background tabs (invisible,
/// underneath). Moving views in and out of one container keeps every page alive across switches.
struct WebViewHost: NSViewRepresentable {
    let tab: BrowserTab?
    let live: [BrowserTab]
    let configuration: WKWebViewConfiguration
    let delegate: WebViewDelegate
    let takeFocus: Bool

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        let front = tab?.loadedWebView(configuration: configuration, delegate: delegate)
        let back = live.compactMap(\.webView).filter { $0 !== front }
        let wanted = back + [front].compactMap { $0 }
        for view in container.subviews where !wanted.contains(where: { $0 === view }) {
            view.removeFromSuperview()
        }
        for view in wanted {
            view.alphaValue = view === front ? 1 : 0
            if view.superview !== container {
                view.frame = container.bounds
                view.autoresizingMask = [.width, .height]
                container.addSubview(view, positioned: .below, relativeTo: nil)
            }
        }
        guard let front else { return }
        if container.subviews.last !== front { container.addSubview(front, positioned: .above, relativeTo: nil) }
        // A newly shown page gets the keyboard, unless the command field is taking it.
        if context.coordinator.lastFront !== front, takeFocus {
            DispatchQueue.main.async { front.window?.makeFirstResponder(front) }
        }
        context.coordinator.lastFront = front
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var lastFront: WKWebView?
    }
}

/// Shown in place of a page that is playing in the floating picture-in-picture panel.
struct PoppedOutPlaceholder: View {
    let tab: BrowserTab

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "pip").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text("Playing in Picture in Picture").font(.headline)
            Button("Bring Back") { PopOutPlayer.shared.close() }
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

struct LoadingBar: View {
    let tab: BrowserTab
    let space: Space

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Theme.accent(for: space))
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
            RadialGradient(colors: [Theme.accent(for: store.activeSpace).opacity(scheme == .dark ? 0.10 : 0.12), .clear],
                           center: .center, startRadius: 0, endRadius: 520)
        }
        .background(.background) // opaque: kept-alive pages sit underneath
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
