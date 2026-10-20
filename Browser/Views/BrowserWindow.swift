import SwiftUI
import WebKit

struct BrowserWindow: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebarWidth") private var sidebarWidth = 268.0
    @AppStorage(AppearanceKey.roundness) private var roundness = 1.0
    @AppStorage(AppearanceKey.transparency) private var transparency = 0.5
    @AppStorage(AppearanceKey.material) private var material = SidebarMaterial.liquid
    @State private var peeking = false
    @State private var appeared = false

    /// Wider while the library is open, so its rail and forms fit; the saved width is untouched.
    private var shownSidebarWidth: CGFloat {
        store.library?.sidebarWidth(normal: CGFloat(sidebarWidth)) ?? CGFloat(sidebarWidth)
    }

    var body: some View {
        // Chrome (sidebar, backdrop, floating field) follows the Space: dark Spaces stay dark in light mode.
        let chrome: ColorScheme = Theme.prefersDarkChrome(store.activeSpace) ? .dark : scheme
        HStack(spacing: 0) {
            // Always mounted: hiding slides it out and shrinks its slot to zero instead of removing it,
            // so showing it again doesn't rebuild the tab list (that rebuild made the toggle stutter).
            Sidebar()
                .environment(\.colorScheme, chrome)
                .frame(width: shownSidebarWidth)
                .overlay(alignment: .trailing) {
                    if store.library == nil && store.isSidebarVisible { ResizeHandle(width: $sidebarWidth) }
                }
                .opacity(store.isSidebarVisible ? 1 : 0)
                // The library takes real room instead of covering the page: the panel slides over and
                // PageContainer keeps the page's width until the spring lands, so it reflows once.
                .frame(width: store.isSidebarVisible ? shownSidebarWidth : 0, alignment: .leading)
                .zIndex(1)
                .allowsHitTesting(store.isSidebarVisible)
                .accessibilityHidden(!store.isSidebarVisible)
            ContentPanel()
                .allowsHitTesting(store.linkPreview == nil)
                .accessibilityHidden(store.linkPreview != nil)
                .overlay {
                    if store.commandMode == .newTab { NewTabOverlay().environment(\.colorScheme, chrome) }
                }
                .overlay {
                    LinkPreviewOverlay().environment(\.colorScheme, chrome)
                }
                .clipShape(Theme.panelShape(roundness))
                .animation(reduceMotion ? nil : Theme.fade, value: store.commandMode == .newTab)
                .environment(\.sidebarFootprint, store.isSidebarVisible ? shownSidebarWidth + 6 : Theme.windowInset)
                // Flush window edges let the concentric corners inherit the full window radius.
                .padding(.vertical, store.linkPreview == nil ? 0 : Theme.windowInset)
                .padding(.trailing, store.linkPreview == nil ? 0 : Theme.windowInset)
                .padding(.leading, store.isSidebarVisible ? 6 : Theme.windowInset)
        }
        .overlay(alignment: .leading) {
            // Focus mode: touching the left edge slides the sidebar in over the page, like Arc.
            if !store.isSidebarVisible {
                if peeking {
                    Sidebar(floating: true)
                        .frame(width: shownSidebarWidth)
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
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                } else {
                    Color.clear.frame(width: 6).contentShape(Rectangle())
                        .onHover { if $0 { peeking = true } }
                }
            }
        }
        .animation(reduceMotion ? Theme.fade : Theme.motion, value: peeking)
        .animation(reduceMotion ? nil : Theme.motion, value: store.library)
        .onChange(of: store.isSidebarVisible) { peeking = false }
        .onChange(of: store.commandMode) { if store.commandMode != nil { store.closeLinkPreview() } }
        .onChange(of: store.selectedTab?.id) { old, new in
            let tabs = store.spaces.flatMap(\.allTabs)
            PopOutPlayer.shared.selectionChanged(from: tabs.first { $0.id == old }, to: tabs.first { $0.id == new })
        }
        .overlay(alignment: .top) {
            // Focus mode: the command field floats over the page instead of living in the sidebar.
            if !store.isSidebarVisible && store.commandMode == .navigate {
                CommandField(floating: true)
                    .environment(\.colorScheme, chrome)
                    .frame(width: 560)
                    .padding(.top, 72)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(nil, value: store.commandMode != nil)
        // The margins around the page move the window. Not windowBackgroundDragBehavior: that also
        // claims presses on the page under the title bar, so text there dragged and zoomed the window.
        .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .background(TrafficLights(hidden: !store.isSidebarVisible) { frame in
            if store.windowControls != frame { store.windowControls = frame }
        })
        .containerBackground(for: .window) {
            // Frosted window with the Space's gradient washed over it; the hue animates on Space switch.
            ZStack {
                Rectangle().fill(Theme.backdropMaterial(material))
                Theme.windowGradient(for: store.activeSpace, dark: chrome == .dark)
                    .opacity(Theme.backdropTintOpacity(transparency, dark: chrome == .dark, space: store.activeSpace))
            }
            .environment(\.colorScheme, chrome)
            .animation(Theme.fade, value: store.activeSpace.themeKey)
        }
        .ignoresSafeArea()
        .environment(\.roundness, roundness)
        .opacity(appeared ? 1 : 0.9)
        .onAppear {
            withAnimation(Theme.fade) { appeared = true }
        }
    }
}

struct ContentPanel: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.roundness) private var roundness

    var body: some View {
        let tab = store.selectedTab
        let split = store.splitTab(in: store.activeSpace)
        let showsPage = tab.map { ($0.url != nil || $0.isLoaded) && !$0.isPoppedOut } ?? false
        // Calls and playing media in other tabs stay attached (behind the page) so WebKit keeps them
        // running at full speed instead of throttling them as hidden.
        let live = store.spaces.flatMap(\.allTabs).filter {
            $0.keepsAlive && !$0.isPoppedOut && $0.id != tab?.id && $0.id != split?.id
        }
        HStack(spacing: 6) {
            panel(seeThrough: isSeeThrough(tab)) {
                ZStack(alignment: .top) {
                    WebViewHost(tab: showsPage ? tab : nil, live: live, configuration: store.activeSpace.configuration,
                                delegate: store.delegate, takeFocus: store.commandMode == nil, spaceID: store.activeSpaceID,
                                attachmentRevision: tab?.viewAttachmentRevision ?? 0)
                    if showsPage, let tab {
                        LoadingBar(tab: tab, space: store.activeSpace)
                    } else if let tab, tab.isPoppedOut {
                        PoppedOutPlaceholder(tab: tab)
                    } else {
                        StartPage()
                    }
                }
                .animation(Theme.fade, value: tab?.isPoppedOut)
            }
            if let split {
                // Split view: the second tab on the right, with its own small header.
                panel(seeThrough: isSeeThrough(split)) {
                    ZStack(alignment: .top) {
                        WebViewHost(tab: split, live: [], configuration: store.activeSpace.configuration,
                                    delegate: store.delegate, takeFocus: false, spaceID: store.activeSpaceID,
                                    attachmentRevision: split.viewAttachmentRevision)
                        LoadingBar(tab: split, space: store.activeSpace)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { SplitHeader(tab: split) }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(Theme.motion, value: split?.id)
        .environment(\.pageWidthShare, split == nil ? 1 : 0.5)
    }

    /// See-through sites (site settings) show the window's frosted Space colour, a little darker.
    private func isSeeThrough(_ tab: BrowserTab?) -> Bool {
        SitePermissions.host(of: tab?.url).map(ElementZapper.shared.isSeeThrough) ?? false
    }

    private func panel(seeThrough: Bool, @ViewBuilder content: () -> some View) -> some View {
        content()
            .clipShape(Theme.panelShape(roundness))
            .background {
                Theme.panelShape(roundness)
                    .fill(seeThrough ? AnyShapeStyle(.black.opacity(0.28)) : AnyShapeStyle(.background))
            }
    }
}

/// Title of the right-hand split tab, with swap and close.
private struct SplitHeader: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab

    var body: some View {
        HStack(spacing: 6) {
            TabIcon(tab: tab, space: store.activeSpace, size: 14)
            Text(tab.displayTitle).lineLimit(1).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 4)
            Button { store.focusSplit() } label: { Image(systemName: "arrow.left.arrow.right") }
                .help("Switch Split Sides")
            Button { store.closeSplit() } label: { Image(systemName: "xmark") }
                .help("Close Split View")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.bar)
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
    let spaceID: UUID
    let attachmentRevision: Int

    func makeNSView(context: Context) -> PageContainer {
        let container = PageContainer()
        container.wantsLayer = true
        container.clipsToBounds = true
        context.coordinator.footprint = context.environment.sidebarFootprint
        return container
    }

    func updateNSView(_ container: PageContainer, context: Context) {
        // The sidebar is about to change width: tell the container before the animated frames arrive.
        let footprint = context.environment.sidebarFootprint
        if let previous = context.coordinator.footprint, previous != footprint {
            container.expectWidthChange(by: (previous - footprint) * (context.environment.pageWidthShare))
        }
        context.coordinator.footprint = footprint
        // Fade the host, never rebuild or snapshot a live page (video and calls keep running).
        if let previous = context.coordinator.spaceID, previous != spaceID {
            let fade = CABasicAnimation(keyPath: "opacity")
            if container.layer?.animation(forKey: "spaceChange") != nil {
                fade.fromValue = container.layer?.presentation()?.opacity ?? 1
            } else {
                fade.fromValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.95 : 0.8
            }
            fade.toValue = 1
            fade.duration = 0.18
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            container.layer?.add(fade, forKey: "spaceChange")
        }
        context.coordinator.spaceID = spaceID
        let front = tab?.loadedPageView(configuration: configuration, delegate: delegate)
        let back = live.compactMap(\.pageView).filter { $0 !== front }
        let wanted = back + [front].compactMap { $0 }
        for view in container.subviews where !wanted.contains(where: { $0 === view }) {
            view.removeFromSuperview()
        }
        for view in wanted {
            view.alphaValue = view === front ? 1 : 0
            if view.superview !== container {
                view.autoresizingMask = []
                container.addSubview(view, positioned: .below, relativeTo: nil)
                container.layoutPages()
            }
        }
        guard let front else { return }
        if container.subviews.last !== front { container.addSubview(front, positioned: .above, relativeTo: nil) }
        container.layoutPages()
        // A newly shown page gets the keyboard, unless the command field is taking it.
        if context.coordinator.lastFront !== front, takeFocus {
            let webView = tab?.webView
            DispatchQueue.main.async { webView?.window?.makeFirstResponder(webView) }
        }
        context.coordinator.lastFront = front
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var lastFront: NSView?
        var spaceID: UUID?
        var footprint: CGFloat?
    }
}

extension EnvironmentValues {
    /// Width the sidebar takes from the window, so pages can see a resize coming.
    @Entry var sidebarFootprint: CGFloat = 0
    /// Part of a sidebar width change a page panel absorbs (half each in split view).
    @Entry var pageWidthShare: CGFloat = 1
}

/// Holds the web views. Resizing a page reflows it, and sites like YouTube reflow badly when that
/// happens on every frame of a sidebar animation. So while the panel's width animates, pages keep
/// the wider of the start and end widths, clipped, take the final width in one step as the animation
/// lands, and ignore the spring's sub-pixel tail. A shrinking panel carries the page along by its
/// leading edge (the sidebar pushes it); a growing one reveals it already at its final width.
final class PageContainer: NSView {
    private var frozenWidth: CGFloat?
    private var target: CGFloat = 0
    private var pinLeading = false
    private var release: DispatchWorkItem?

    func expectWidthChange(by delta: CGFloat) {
        guard abs(delta) > 0.5, bounds.width > 0 else { return }
        let start = frozenWidth == nil ? bounds.width : target
        target = start + delta
        pinLeading = delta < 0
        frozenWidth = max(frozenWidth ?? 0, start, target)
        layoutPages()
        scheduleRelease(after: 0.6) // in case the animation is interrupted and never lands
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        if frozenWidth != nil, abs(bounds.width - target) < 2 {
            frozenWidth = target
            scheduleRelease(after: 0.12) // once the frames stop coming
        }
        layoutPages()
    }

    private func scheduleRelease(after delay: TimeInterval) {
        release?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.frozenWidth = nil
            self?.layoutPages()
        }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func layoutPages() {
        let width = frozenWidth ?? bounds.width
        let x = frozenWidth != nil && pinLeading ? bounds.minX : bounds.maxX - width
        let frame = NSRect(x: x, y: 0, width: width, height: bounds.height)
        // Background calls retain their viewport, avoiding grid re-layout and video renegotiation.
        for view in subviews where (view.alphaValue > 0 || view.frame.isEmpty) && view.frame != frame {
            view.frame = frame
        }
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

/// ⌘T: the page blurs behind a centred command field with suggestions; the tab opens on submit.
struct NewTabOverlay: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.roundness) private var roundness

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Theme.panelShape(roundness)
                    .fill(.ultraThinMaterial)
                    .onTapGesture {
                        store.commandMode = nil
                        store.focusWebView()
                    }
                CommandField(floating: true)
                    .frame(width: min(600, geo.size.width - 48))
                    .padding(.top, geo.size.height * 0.28)
            }
        }
        .transition(.opacity)
    }
}

/// Blank tab: a glass search pill in the middle of the page that opens the new-tab field.
struct StartPage: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .medium))
            Text("Search or type a URL")
                .font(.system(size: 17))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 54)
        .frame(maxWidth: 560)
        .glassEffect(.regular, in: .capsule)
        .contentShape(Capsule())
        .onTapGesture { store.newTab() }
        .opacity(store.commandMode == .newTab ? 0 : 1)
        .padding(.horizontal, 40)
        .offset(y: -40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Faint echo of the Space colour so the empty page doesn't read as a dead grey slab.
            RadialGradient(colors: [Theme.accent(for: store.activeSpace).opacity(scheme == .dark ? 0.10 : 0.12), .clear],
                           center: .center, startRadius: 0, endRadius: 520)
        }
        .background(.background) // opaque: kept-alive pages sit underneath
        // A blank page is there to be searched from: open the field straight away, unless a Space
        // switch just landed here (then the pill waits for a click).
        .onAppear { openSearchIfFresh() }
        .onChange(of: store.selectedTab?.id) { openSearchIfFresh() }
    }

    private func openSearchIfFresh() {
        guard store.commandMode == nil, store.selectedTab?.id != store.landedTabID else { return }
        store.newTab()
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

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { PassthroughView() }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.hidden = hidden
        context.coordinator.report = report
        // The view has no window during its first update pass.
        DispatchQueue.main.async { context.coordinator.attach(to: view.window) }
    }

    final class Coordinator: NSObject {
        private weak var window: NSWindow?
        private var enteringFullScreen = false
        var hidden = false
        var report: ((CGRect) -> Void)?

        func attach(to window: NSWindow?) {
            guard let window else { return }
            if self.window !== window {
                NotificationCenter.default.removeObserver(self)
                self.window = window
                enteringFullScreen = false
                for name in [NSWindow.willEnterFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                             NSWindow.didExitFullScreenNotification, NSWindow.didResizeNotification,
                             NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window)
                }
            }
            window.animationBehavior = .documentWindow
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            update()
        }

        /// Native unified metrics align the traffic lights and the sidebar in windowed mode.
        private func installToolbar(in window: NSWindow) {
            window.toolbar = NSToolbar(identifier: "browser")
            window.toolbarStyle = .unified
        }

        @objc private func windowChanged(_ notification: Notification) {
            if notification.name == NSWindow.willEnterFullScreenNotification { enteringFullScreen = true }
            if notification.name == NSWindow.didEnterFullScreenNotification || notification.name == NSWindow.didExitFullScreenNotification {
                enteringFullScreen = false
            }
            // Measure after AppKit lays out the restored title bar, outside its notification callback.
            DispatchQueue.main.async { [weak self] in self?.update() }
        }

        private func update() {
            guard let window, let content = window.contentView else { return }
            let fullScreen = enteringFullScreen || window.styleMask.contains(.fullScreen)
            // A window restored straight into full screen never posts the enter notifications, and
            // a toolbar present then leaves a grey title bar strip over the page even once hidden.
            // So it gets no toolbar until it leaves full screen.
            if window.toolbar == nil, !window.styleMask.contains(.fullScreen) { installToolbar(in: window) }
            if window.toolbar?.isVisible == fullScreen { window.toolbar?.isVisible = !fullScreen }
            var cluster = CGRect.null
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.isHidden = hidden
                cluster = cluster.union(content.convert(button.bounds, from: button))
            }
            // Full-screen traffic lights live in AppKit's auto-revealing title bar, not this row.
            if fullScreen { report?(.zero); return }
            guard !cluster.isNull else { return }
            if !content.isFlipped { cluster.origin.y = content.bounds.height - cluster.maxY }
            report?(cluster.integral)
        }
    }
}
