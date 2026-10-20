import SwiftUI

struct LinkPreviewOverlay: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let tab = store.linkPreview {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(.black.opacity(0.12))
                        .contentShape(Rectangle())
                        .onTapGesture { store.closeLinkPreview() }
                        .transition(.opacity)
                    WebViewHost(tab: tab, live: [], configuration: store.activeSpace.configuration,
                                delegate: store.delegate, takeFocus: true, spaceID: store.activeSpaceID,
                                attachmentRevision: tab.viewAttachmentRevision)
                        .overlay(alignment: .top) { LoadingBar(tab: tab, space: store.activeSpace) }
                    .clipShape(.rect(cornerRadius: Theme.panelRadius))
                    .background {
                        RoundedRectangle(cornerRadius: Theme.panelRadius)
                            .fill(.background)
                            .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.panelRadius)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .frame(width: min(1040, max(180, geometry.size.width - 128)),
                           height: min(780, max(180, geometry.size.height - 96)))
                    .overlay(alignment: .topTrailing) {
                        VStack(spacing: 10) {
                            GlassCircleButton(symbol: "xmark", label: "Close Preview") { store.closeLinkPreview() }
                                .keyboardShortcut(.escape, modifiers: [])
                            GlassCircleButton(symbol: "arrow.up.right.square", label: "Open in Window") {
                                if let id = store.detachLinkPreview() { openWindow(id: "link-preview-window", value: id) }
                            }
                            GlassCircleButton(symbol: "hand.raised.slash", label: "Never Preview Links on This Site") {
                                store.excludeLinkPreviewHost()
                            }
                            .help(String(localized: "Never preview links on \(store.linkPreviewSourceHost ?? "")"))
                        }
                        .offset(x: 46)
                    }
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(store.linkPreview != nil)
        .animation(reduceMotion || store.linkPreview == nil ? Theme.fade : Theme.previewReveal,
                   value: store.linkPreview?.id)
    }
}

struct LinkPreviewWindowRoot: View {
    let id: UUID

    var body: some View {
        if let store = LinkPreviewWindows.stores[id] {
            BrowserRoot(store: store)
                .onDisappear {
                    store.closeAll()
                    LinkPreviewWindows.stores.removeValue(forKey: id)
                }
        }
    }
}
