import Foundation
import WebKit

@MainActor
final class TrackerBlocker {
    static let shared = TrackerBlocker()
    static let identifier = "browser-trackers-v1"
    static let blockTrackersKey = "settings.blockTrackers"

    private(set) var ruleList: WKContentRuleList?
    private var isCompiling = false

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: blockTrackersKey) as? Bool ?? true
    }

    /// Bundled rules JSON fallback if file resource cannot be resolved.
    private static let fallbackRulesJSON = """
    [
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?doubleclick\\\\.net[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?google-analytics\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?googletagmanager\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?googleadservices\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?connect\\\\.facebook\\\\.net[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?facebook\\\\.net[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?scorecardresearch\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?hotjar\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?segment\\\\.io[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?mixpanel\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?criteo\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?taboola\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?outbrain\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?adnxs\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://([^/]+\\\\.)?amazon-adsystem\\\\.com[:/]", "load-type": ["third-party"]}, "action": {"type": "block"}}
    ]
    """

    func setup(with store: BrowserStore) async {
        let list = await loadOrCompile()
        guard let list else { return }
        self.ruleList = list
        if Self.isEnabled {
            for space in store.spaces {
                apply(to: space)
            }
        }
    }

    func apply(to space: Space) {
        guard let ruleList, Self.isEnabled else { return }
        space.configuration.userContentController.remove(ruleList)
        space.configuration.userContentController.add(ruleList)
    }

    func setEnabled(_ enabled: Bool, in store: BrowserStore) {
        UserDefaults.standard.set(enabled, forKey: Self.blockTrackersKey)
        guard let ruleList else { return }
        for space in store.spaces {
            let controller = space.configuration.userContentController
            controller.remove(ruleList)
            if enabled {
                controller.add(ruleList)
            }
            for tab in space.allTabs {
                if let webView = tab.webView {
                    webView.configuration.userContentController.remove(ruleList)
                    if enabled {
                        webView.configuration.userContentController.add(ruleList)
                    }
                }
            }
        }
    }

    private func loadOrCompile() async -> WKContentRuleList? {
        guard !isCompiling else { return ruleList }
        isCompiling = true
        defer { isCompiling = false }

        let store = WKContentRuleListStore.default() ?? {
            let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "BrowserRuleListStore")
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return WKContentRuleListStore(url: url)
        }()

        if let cached = try? await store.contentRuleList(forIdentifier: Self.identifier) {
            return cached
        }

        let jsonString = Self.loadRulesJSON()
        do {
            return try await store.compileContentRuleList(forIdentifier: Self.identifier, encodedContentRuleList: jsonString)
        } catch {
            NSLog("%@", "Failed to compile content rule list: \(error)")
            return nil
        }
    }

    private static func loadRulesJSON() -> String {
        // Try bundled resource first
        if let url = Bundle.main.url(forResource: "trackers", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        // Try direct file path relative to main bundle or repo
        let directPath = Bundle.main.bundlePath + "/Contents/Resources/trackers.json"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: directPath)),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        let devPath = "Browser/Resources/trackers.json"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: devPath)),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return fallbackRulesJSON
    }
}
