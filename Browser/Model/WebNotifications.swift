import AppKit
import UserNotifications
import WebKit

/// Web notifications for WKWebView, which has none on macOS: a small `Notification` stand-in in the
/// page posts to Eclipse, which asks once per site and shows them in Notification Center. Clicking one
/// brings its tab forward. Covers WhatsApp, Gmail, Calendar, Teams and the like (not Push API).
final class WebNotifications: NSObject, WKScriptMessageHandlerWithReply, UNUserNotificationCenterDelegate {
    static let shared = WebNotifications()

    /// One prompt per site per launch at most, so a page can't nag.
    private var askedThisRun: Set<String> = []

    func install(on controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: .page, name: "eclipseNotify")
        controller.addUserScript(WKUserScript(source: Self.shim, injectionTime: .atDocumentStart, forMainFrameOnly: true,
                                              in: .page))
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let host = message.frameInfo.securityOrigin.host.lowercased()
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let webView = message.webView
        else { return ("denied", nil) }
        let decision = SitePermissions.shared.notificationDecision(for: host)
        switch body["kind"] as? String {
        case "query":
            return (Self.state(decision), nil)
        case "request":
            guard decision == .ask else { return (Self.state(decision), nil) }
            return (Self.state(await ask(host: host, in: webView)), nil)
        case "show":
            guard decision == .allow else { return (false, nil) }
            show(title: body["title"] as? String ?? host, body: body["body"] as? String ?? "",
                 tag: body["tag"] as? String ?? "", host: host, webView: webView)
            return (true, nil)
        default:
            return (nil, nil)
        }
    }

    private static func state(_ decision: SiteDecision) -> String {
        switch decision {
        case .allow: "granted"
        case .deny: "denied"
        case .ask: "default"
        }
    }

    /// Only the visible tab may ask, never over another sheet.
    private func ask(host: String, in webView: WKWebView) async -> SiteDecision {
        guard let window = webView.window, window.attachedSheet == nil, askedThisRun.insert(host).inserted else { return .ask }
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(host)” wants to show notifications")
        alert.informativeText = String(localized: "You can change this later in the site’s settings.")
        alert.addButton(withTitle: String(localized: "Allow"))
        alert.addButton(withTitle: String(localized: "Don’t Allow"))
        let allowed = await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
        let decision: SiteDecision = allowed ? .allow : .deny
        SitePermissions.shared.setNotifications(decision, for: host)
        if allowed { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        return decision
    }

    private func show(title: String, body: String, tag: String, host: String, webView: WKWebView) {
        let store = (webView.navigationDelegate as? WebViewDelegate)?.store
        guard let tab = store?.tab(for: webView) else { return }
        // The page on screen in the front window already has the user's attention.
        if NSApp.isActive, webView.window?.isKeyWindow == true, store?.selectedTab?.id == tab.id { return }
        let content = UNMutableNotificationContent()
        content.title = String(title.prefix(200))
        content.subtitle = host
        content.body = String(body.prefix(500))
        content.sound = .default
        content.userInfo = ["tab": tab.id.uuidString]
        content.threadIdentifier = host
        // A tag replaces the earlier notification with the same tag, as on the web.
        let id = tag.isEmpty ? UUID().uuidString : "\(host)-\(tag)"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["tab"] as? String
        await MainActor.run {
            NSApp.activate()
            guard let id, let store = BrowserStore.main, let tab = store.tab(id: id) else { return }
            store.select(tab)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .sound] }

    /// Page-world stand-in. Permission starts as "default" and is corrected as soon as Eclipse answers.
    private static let shim = """
        (() => {
          const post = m => window.webkit.messageHandlers.eclipseNotify.postMessage(m);
          let permission = 'default';
          post({ kind: 'query' }).then(p => { permission = p; }).catch(() => {});
          class Notification extends EventTarget {
            constructor(title, options = {}) {
              super();
              this.title = String(title); this.body = String(options.body ?? ''); this.tag = String(options.tag ?? '');
              this.icon = options.icon ?? ''; this.data = options.data ?? null;
              this.onclick = null; this.onshow = null; this.onclose = null; this.onerror = null;
              post({ kind: 'show', title: this.title, body: this.body, tag: this.tag }).then(ok => {
                const type = ok ? 'show' : 'error';
                this.dispatchEvent(new Event(type)); this['on' + type]?.(new Event(type));
              });
            }
            close() {}
            static get permission() { return permission; }
            static requestPermission(callback) {
              return post({ kind: 'request' }).then(p => { permission = p; callback?.(p); return p; });
            }
          }
          Object.defineProperty(Notification, 'maxActions', { value: 0 });
          Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });
        })();
        """
}
