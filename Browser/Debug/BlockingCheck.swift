#if DEBUG
import AppKit
import WebKit

@MainActor enum BlockingCheck {
    static func run(report: String, port: Int) {
        Task {
            var failures: [String] = []
            let blocker = TrackerBlocker.shared
            blocker.setAutomaticUpdates(false)
            await blocker.prepare()
            guard blocker.isReady else {
                finish("FAIL: " + (blocker.errorMessage ?? "rules not ready"), report: report)
                return
            }
            if blocker.counts[BlockingFilter.ublock.rawValue, default: 0] < 19_000 { failures.append("uBlock lists missing") }
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            blocker.install(on: configuration.userContentController)
            let other = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "eclipse-blocking-test-independent",
                encodedContentRuleList: #"[{"trigger":{"url-filter":"always-blocked"},"action":{"type":"block"}}]"#)
            if let other { configuration.userContentController.add(other) }
            let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
            let peerConfig = WKWebViewConfiguration()
            peerConfig.websiteDataStore = .nonPersistent()
            blocker.install(on: peerConfig.userContentController)
            let peer = WKWebView(frame: view.frame, configuration: peerConfig)

            @MainActor func probe(_ label: String, ad: Bool, tracker: Bool, custom: Bool, hidden: Bool, in webView: WKWebView? = nil) async {
                let webView = webView ?? view
                webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/page?step=\(label)")!, cachePolicy: .reloadIgnoringLocalCacheData))
                var result: [String: Bool]?
                for _ in 0..<200 {
                    try? await Task.sleep(for: .milliseconds(50))
                    if !webView.isLoading,
                       let value = try? await webView.evaluateJavaScript("window.probe || null") as? [String: Bool] {
                        result = value
                        break
                    }
                }
                guard let result else { failures.append(label + ": page timed out"); return }
                let expected = ["allowed": true, "ad": ad, "tracker": tracker, "custom": custom, "hidden": hidden,
                                "unrelated": webView === view ? false : true]
                if result != expected { failures.append("\(label): expected \(expected), got \(result)") }
            }

            await probe("protected", ad: false, tracker: false, custom: true, hidden: true)
            blocker.setEnabled(false)
            await probe("disabled", ad: true, tracker: true, custom: true, hidden: false)
            await probe("second-controller", ad: true, tracker: true, custom: true, hidden: false, in: peer)
            blocker.setEnabled(true)
            blocker.setFilter(.ads, enabled: false)
            await probe("trackers-only", ad: true, tracker: false, custom: true, hidden: false)
            blocker.setFilter(.ads, enabled: true)
            blocker.setFilter(.trackers, enabled: false)
            await probe("ads-only", ad: false, tracker: true, custom: true, hidden: true)
            blocker.setFilter(.trackers, enabled: true)
            await blocker.setCosmetic(false)
            await probe("cosmetic-off", ad: false, tracker: false, custom: true, hidden: false)
            await blocker.setCosmetic(true)
            await blocker.saveCustomDomains("localhost")
            await probe("custom", ad: false, tracker: false, custom: false, hidden: true)
            await blocker.setSite("127.0.0.1", enabled: false)
            await probe("allowlist", ad: true, tracker: true, custom: true, hidden: false)
            await probe("allowlist-peer", ad: true, tracker: true, custom: true, hidden: false, in: peer)
            await blocker.setSite("127.0.0.1", enabled: true)
            await probe("restored", ad: false, tracker: false, custom: false, hidden: true)
            let saved = blocker.settings.customDomains
            await blocker.saveCustomDomains("*.bad")
            if blocker.settings.customDomains != saved || blocker.errorMessage == nil { failures.append("invalid custom edit replaced rules") }
            await blocker.testInvalidReplacement()
            if !blocker.isReady || blocker.errorMessage == nil { failures.append("invalid update discarded working protection") }
            await probe("failed-update", ad: false, tracker: false, custom: false, hidden: true)
            if ProcessInfo.processInfo.environment["BROWSER_BLOCKING_UPDATE_CHECK"] == "1" {
                await blocker.updateLists()
                if blocker.errorMessage != nil || blocker.updatedAt == nil { failures.append("live update failed: " + (blocker.errorMessage ?? "no timestamp")) }
                await probe("updated", ad: false, tracker: false, custom: false, hidden: true)
            }
            if ProcessInfo.processInfo.environment["BROWSER_BLOCKING_YOUTUBE_CHECK"] == "1" {
                // Live page: the scriptlet must be injected, allowed by the gate, and strip the ad schedule.
                view.load(URLRequest(url: URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!))
                var state: [String: Bool]?
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(500))
                    state = try? await view.evaluateJavaScript("""
                        (r => r?.videoDetails ? { video: true, ads: 'adPlacements' in r || 'playerAds' in r,
                          gated: [...document.querySelectorAll('style')].some(s => s.textContent.includes('ytd-ad-slot-renderer')) } : null)
                        (window.ytInitialPlayerResponse)
                        """) as? [String: Bool]
                    if state != nil { break }
                }
                if state != ["video": true, "ads": false, "gated": true] { failures.append("YouTube: \(state ?? [:])") }
            }
            if let other { try? await WKContentRuleListStore.default().removeContentRuleList(forIdentifier: other.identifier) }
            finish(failures.isEmpty
                ? "PASS: bundled filters, actual ad/tracker request blocking, cosmetic toggle, global and per-list switches, multiple controllers, custom domains, site exceptions, independent rules and failed-update preservation"
                : "FAIL: " + failures.joined(separator: "; "), report: report)
        }
    }

    private static func finish(_ result: String, report: String) {
        try? (result + "\n").write(toFile: report, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
