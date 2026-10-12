import SwiftUI
import WebKit

struct BrowserWindow: View {
    @Environment(BrowserStore.self) private var store
    @AppStorage("sidebarWidth") private var sidebarWidth = 260.0

    var body: some View {
        HStack(spacing: 0) {
            if store.isSidebarVisible {
                Sidebar()
                    .frame(width: sidebarWidth)
                    .overlay(alignment: .trailing) { ResizeHandle(width: $sidebarWidth) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            ContentPanel()
                .padding(.vertical, 8)
                .padding(.trailing, 8)
                .padding(.leading, store.isSidebarVisible ? 0 : 8)
        }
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
        .background(TrafficLights(hidden: !store.isSidebarVisible))
        .containerBackground(for: .window) {
            ZStack {
                Rectangle().fill(.thinMaterial)
                Color(hue: store.activeSpace.hue, saturation: 0.45, brightness: 0.75).opacity(0.22)
            }
            .animation(.easeInOut(duration: 0.35), value: store.activeSpace.hue)
        }
        .ignoresSafeArea()
    }
}

struct ContentPanel: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        ZStack(alignment: .top) {
            if let tab = store.selectedTab {
                WebViewHost(tab: tab, configuration: store.activeSpace.configuration, delegate: store.delegate,
                            takeFocus: store.commandMode == nil)
                LoadingBar(tab: tab, hue: store.activeSpace.hue)
            } else {
                StartPage()
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        // Shadow on a static shape, not on the hosted web view, so page scrolling never re-renders it.
        .background {
            RoundedRectangle(cornerRadius: 10).fill(.background)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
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
        container.layer?.cornerRadius = 10
        container.layer?.masksToBounds = true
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

struct StartPage: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("⌘T").font(.system(size: 28, weight: .semibold, design: .rounded))
            Text("Open a tab").foregroundStyle(.secondary)
        }
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// Hides the window's traffic lights in focus mode so nothing sits over the page.
struct TrafficLights: NSViewRepresentable {
    let hidden: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let hidden = hidden
        // The view has no window during its first update pass.
        DispatchQueue.main.async {
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                view.window?.standardWindowButton(kind)?.isHidden = hidden
            }
        }
    }
}
