import SwiftUI
import WebKit

/// Floating controls over the page's top-right corner: find bar, page assistant, short notices.
struct PageOverlays: View {
    @Environment(BrowserStore.self) private var store
    private var assistant: PageAssistant { .shared }
    private var translator: Translator { .shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if store.isFindBarVisible, let tab = store.linkPreview ?? store.selectedTab, tab.isLoaded {
                FindBar(tab: tab)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            if let id = assistant.tabID, id == store.selectedTab?.id {
                AssistantPanel()
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
            if translator.runningTabID == store.selectedTab?.id, translator.runningTabID != nil {
                Notice(symbol: "translate", text: "Translating…", progress: true)
            }
            if let message = translator.message {
                Notice(symbol: "info.circle", text: LocalizedStringKey(message), progress: false)
                    .task {
                        try? await Task.sleep(for: .seconds(3))
                        translator.message = nil
                    }
            }
        }
        .padding(.top, 18)
        .padding(.trailing, 22)
        .animation(Theme.motion, value: store.isFindBarVisible)
        .animation(Theme.motion, value: assistant.tabID)
        .animation(Theme.motion, value: translator.message)
    }
}

private struct Notice: View {
    let symbol: String
    let text: LocalizedStringKey
    let progress: Bool

    var body: some View {
        HStack(spacing: 8) {
            if progress { ProgressView().controlSize(.small) } else { Image(systemName: symbol) }
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .glassEffect(.regular, in: .capsule)
    }
}

// MARK: Find

/// ⌘F: finds as you type; Return / ⌘G next, ⇧Return / ⇧⌘G previous, Escape closes.
struct FindBar: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab
    @State private var text = ""
    @State private var found: Bool?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find on Page", text: $text)
                .textFieldStyle(.plain)
                .frame(width: 180)
                .focused($focused)
                .onSubmit { find(backwards: NSEvent.modifierFlags.contains(.shift)) }
                .onKeyPress(.escape) { close(); return .handled }
            if found == false {
                Text("Not found").font(.system(size: 11)).foregroundStyle(.red)
            }
            Button { find(backwards: true) } label: { Image(systemName: "chevron.up") }
                .help("Previous (⇧⌘G)")
            Button { find(backwards: false) } label: { Image(systemName: "chevron.down") }
                .help("Next (⌘G)")
            Button { close() } label: { Image(systemName: "xmark") }
                .help("Close (Esc)")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .glassEffect(.regular, in: .capsule)
        .onAppear { focused = true }
        .onChange(of: text) { find(backwards: false, fromStart: true) }
        .onChange(of: store.findRequest) { _, request in
            if request.focus { focused = true } else { find(backwards: request.backwards) }
        }
    }

    private func find(backwards: Bool, fromStart: Bool = false) {
        guard let webView = tab.webView else { return }
        guard !text.isEmpty else { found = nil; return }
        if fromStart { webView.evaluateJavaScript("getSelection().removeAllRanges()", in: nil, in: .defaultClient, completionHandler: nil) }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        configuration.caseSensitive = false
        Task { found = (try? await webView.find(text, configuration: configuration))?.matchFound ?? false }
    }

    private func close() {
        store.isFindBarVisible = false
        store.focusWebView()
    }
}

// MARK: Assistant

/// On-device summary of the page, with follow-up questions.
struct AssistantPanel: View {
    @State private var question = ""
    private var assistant: PageAssistant { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Page Summary", systemImage: "sparkles").font(.system(size: 13, weight: .semibold))
                Spacer()
                if assistant.isRunning { ProgressView().controlSize(.small) }
                Button { assistant.close() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close")
            }
            ScrollView {
                Text(assistant.answer.isEmpty ? String(localized: "Reading the page…") : assistant.answer)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(assistant.answer.isEmpty ? .secondary : .primary)
            }
            .frame(maxHeight: 340)
            .scrollBounceBehavior(.basedOnSize)
            TextField("Ask about this page", text: $question)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    assistant.ask(question)
                    question = ""
                }
                .disabled(assistant.isRunning)
            Text("Apple Intelligence, on this Mac. Can make mistakes.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 340)
        .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))
    }
}
