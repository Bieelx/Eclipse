import NaturalLanguage
import Observation
import Translation
import WebKit

/// Translates the page in place with Apple's on-device Translation (nothing leaves the Mac). The
/// session comes from a `.translationTask` on the window, which also offers to download languages.
@Observable
final class Translator {
    static let shared = Translator()

    /// Drives the window's `.translationTask`; a new value starts a run.
    var configuration: TranslationSession.Configuration?
    private(set) var translated: Set<UUID> = []
    private(set) var runningTabID: UUID?
    /// Shown briefly when there was nothing to do or translation failed.
    var message: String?

    @ObservationIgnored private weak var pendingTab: BrowserTab?
    @ObservationIgnored private let world = WKContentWorld.world(name: "eclipse-translate")

    static var target: Locale.Language { Locale.preferredLanguages.first.map { Locale.Language(identifier: $0) } ?? Locale.current.language }

    func isTranslated(_ tab: BrowserTab?) -> Bool { tab.map { translated.contains($0.id) } ?? false }

    func toggle(_ tab: BrowserTab?) {
        guard let tab, let webView = tab.webView, runningTabID == nil else { return }
        if translated.remove(tab.id) != nil {
            webView.evaluateJavaScript("window.__eclipseTx?.forEach(e => e.n.nodeValue = e.o); window.__eclipseTx = null",
                                       in: nil, in: world, completionHandler: nil)
            return
        }
        Task {
            let sample = (try? await webView.evaluateJavaScript("document.body?.innerText.slice(0, 3000) ?? ''", in: nil,
                                                                contentWorld: world)) as? String ?? ""
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(sample)
            let source = recognizer.dominantLanguage.map { Locale.Language(identifier: $0.rawValue) }
            if let source, source.languageCode == Self.target.languageCode {
                message = String(localized: "This page is already in your language.")
                return
            }
            pendingTab = tab
            if configuration?.source == source, configuration?.target == Self.target {
                configuration?.invalidate()
            } else {
                configuration = .init(source: source, target: Self.target)
            }
        }
    }

    /// A navigation replaced the page; its translation is gone with it.
    func pageChanged(_ tab: BrowserTab) {
        if tab.id != runningTabID { translated.remove(tab.id) }
    }

    /// Called from `.translationTask` with a ready session.
    func run(_ session: sending TranslationSession) async {
        guard let tab = pendingTab, let webView = tab.webView else { return }
        pendingTab = nil
        runningTabID = tab.id
        defer { runningTabID = nil }
        do {
            try await session.prepareTranslation()
            let texts = try await webView.callAsyncJavaScript(Self.collect, in: nil, contentWorld: world) as? [String] ?? []
            // Batches keep the page updating as it goes instead of all at the end.
            for start in stride(from: 0, to: texts.count, by: 60) {
                let chunk = texts[start..<min(start + 60, texts.count)]
                nonisolated(unsafe) let requests = chunk.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: "\(start + $0.offset)") }
                let responses = try await session.translations(from: requests)
                var list = Array(repeating: "", count: chunk.count)
                for response in responses {
                    if let id = response.clientIdentifier.flatMap(Int.init) { list[id - start] = response.targetText }
                }
                _ = try await webView.callAsyncJavaScript(Self.apply, arguments: ["start": start, "list": list],
                                                          in: nil, contentWorld: world)
            }
            translated.insert(tab.id)
        } catch {
            message = String(localized: "Couldn’t translate this page.")
            NSLog("%@", "Translation failed: \(error)")
        }
    }

    /// Visible text nodes, skipping code, inputs and editors; originals are kept for "Show Original".
    private static let collect = """
        const skip = /^(SCRIPT|STYLE|NOSCRIPT|CODE|PRE|TEXTAREA|KBD|SAMP)$/;
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, { acceptNode: n => {
          const p = n.parentElement;
          if (!p || skip.test(p.tagName) || p.isContentEditable || p.closest('[translate="no"], .notranslate')) return NodeFilter.FILTER_REJECT;
          return /\\p{L}{2}/u.test(n.nodeValue) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
        }});
        const nodes = [];
        while (walker.nextNode() && nodes.length < 5000) nodes.push(walker.currentNode);
        window.__eclipseTx = nodes.map(n => ({ n, o: n.nodeValue }));
        return nodes.map(n => n.nodeValue.trim());
        """

    /// Keeps each node's surrounding whitespace so words don't run together.
    private static let apply = """
        list.forEach((t, i) => {
          const e = window.__eclipseTx?.[start + i];
          if (!e || !t) return;
          const lead = e.o.match(/^\\s*/)[0], trail = e.o.match(/\\s*$/)[0];
          e.n.nodeValue = lead + t + trail;
        });
        """
}
