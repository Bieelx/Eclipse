import AppKit
import AuthenticationServices
import SwiftUI
import WebKit

@main
struct PasswordProbeApp: App {
    @StateObject private var probe = PasswordProbe()

    var body: some Scene {
        WindowGroup("Password Probe", id: "password-probe") {
            HSplitView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Password Probe").font(.title2.bold())
                    Text("Phase 0 · Public APIs only").foregroundStyle(.secondary)
                    TextField("HTTP or HTTPS address", text: $probe.address)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { probe.navigate() }
                    Button("Load test page") { probe.navigate() }
                    Button("Check WebAuthn availability") { Task { await probe.checkWebAuthn() } }
                    Button("Test WebAuthn request on localhost") { Task { await probe.attemptWebAuthn() } }
                    Button("Request browser passkey access") { probe.requestPasskeyAccess() }
                    Button("Request app password credential") { probe.requestPassword() }
                    Button("Load unpacked extension…") { probe.chooseExtension() }
                        .disabled(probe.extensionContext != nil)
                    Button("Show extension popup") { probe.showExtension() }
                        .disabled(probe.extensionContext == nil)
                    Divider()
                    Text("Use a disposable test account. Credential values are never logged.")
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        Text(probe.events.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(20)
                .frame(minWidth: 280, idealWidth: 320, maxWidth: 440)
                WebSurface(webView: probe.webView).frame(minWidth: 480)
            }
            .frame(minWidth: 800, minHeight: 560)
            .task { await probe.start() }
        }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
    }
}

struct WebSurface: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

@MainActor
final class PasswordProbe: NSObject, ObservableObject, WKNavigationDelegate,
    WKWebExtensionControllerDelegate, WKWebExtensionTab, WKWebExtensionWindow,
    ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    @Published var address = "http://localhost:8765/"
    @Published private(set) var events: [String] = []
    @Published private(set) var extensionContext: WKWebExtensionContext?
    let webView: WKWebView
    private let extensionController: WKWebExtensionController
    private let credentialManager = ASAuthorizationWebBrowserPublicKeyCredentialManager()
    private var authorizationController: ASAuthorizationController?
    private var popupWindow: NSWindow?
    private var started = false
    private var pageLoaded = false
    private var availabilityChecked = false
    private var extensionLoaded = false
    private var nativeConnectionObserved = false
    private let smoke = ProcessInfo.processInfo.arguments.contains("--smoke")

    override init() {
        extensionController = WKWebExtensionController(configuration: .nonPersistent())
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.webExtensionController = extensionController
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        extensionController.delegate = self
    }

    func record(_ event: String) {
        events.append(event)
        // Only diagnostic metadata enters this log. Never pass credentials or native message payloads.
        print("PROBE \(event)")
        fflush(stdout)
    }

    func start() async {
        guard !started else { return }
        started = true
        record("OS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        record("Browser passkey authorization: \(credentialManager.authorizationStateForPlatformCredentials.rawValue)")
        record("Signing baseline: no browser credential entitlement or associated domains")
        extensionController.didOpenWindow(self)
        extensionController.didOpenTab(self)
        extensionController.didActivateTab(self)
        if smoke {
            Task {
                try? await Task.sleep(for: .seconds(12))
                if let context = extensionContext {
                    for error in context.errors { record("Extension runtime error: \(error.localizedDescription)") }
                }
                record("SMOKE pageLoaded=\(pageLoaded) availabilityChecked=\(availabilityChecked) extensionLoaded=\(extensionLoaded) nativeConnectionObserved=\(nativeConnectionObserved)")
                let success = pageLoaded && availabilityChecked && (argument(after: "--extension") == nil || extensionLoaded)
                // A passing smoke check tests the harness, not successful credential authentication.
                exit(success ? 0 : 1)
            }
        }
        navigate()
        if let path = argument(after: "--extension") {
            await loadExtension(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private func argument(after key: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: key), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    func navigate() {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            record("Invalid address: enter an HTTP or HTTPS URL")
            return
        }
        pageLoaded = false
        availabilityChecked = false
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        record("Page loaded")
        if smoke {
            Task {
                await checkWebAuthn()
                if ProcessInfo.processInfo.arguments.contains("--webauthn-request") { await attemptWebAuthn() }
            }
            if ProcessInfo.processInfo.arguments.contains("--credential-requests") { requestPasskeyAccess() }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        record("Navigation failed: \((error as NSError).domain) \((error as NSError).code)")
    }

    func checkWebAuthn() async {
        do {
            let result = try await webView.callAsyncJavaScript("""
                const supported = typeof PublicKeyCredential !== 'undefined';
                return JSON.stringify({
                    secureContext: window.isSecureContext,
                    publicKeyCredential: supported,
                    platformAuthenticator: supported ? await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable() : false,
                    conditionalMediation: supported && typeof PublicKeyCredential.isConditionalMediationAvailable === 'function'
                        ? await PublicKeyCredential.isConditionalMediationAvailable() : false
                });
                """, arguments: [:], in: nil, contentWorld: .page)
            availabilityChecked = true
            record("WebAuthn: \(result as? String ?? "No result")")
        } catch {
            record("WebAuthn check failed: \((error as NSError).domain) \((error as NSError).code)")
        }
    }

    func attemptWebAuthn() async {
        guard webView.url?.host == "localhost" else {
            record("WebAuthn request probe is restricted to localhost")
            return
        }
        do {
            let result = try await webView.callAsyncJavaScript("""
                try {
                    const credential = await navigator.credentials.get({ publicKey: {
                        challenge: crypto.getRandomValues(new Uint8Array(32)),
                        rpId: location.hostname, userVerification: 'required', timeout: 5000
                    } });
                    return credential ? 'Credential returned; server verification not performed' : 'No credential returned';
                } catch (error) {
                    return error.name + ': ' + error.message;
                }
                """, arguments: [:], in: nil, contentWorld: .page)
            record("WebAuthn request: \(result as? String ?? "No result")")
        } catch {
            record("WebAuthn request evaluation failed: \((error as NSError).domain) \((error as NSError).code)")
        }
    }

    func requestPasskeyAccess() {
        credentialManager.requestAuthorizationForPublicKeyCredentials { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                self.record("Browser passkey authorization result: \(state.rawValue)")
                if self.smoke && ProcessInfo.processInfo.arguments.contains("--credential-requests") { self.requestPassword() }
            }
        }
    }

    func requestPassword() {
        let controller = ASAuthorizationController(authorizationRequests: [ASAuthorizationPasswordProvider().createRequest()])
        controller.delegate = self
        controller.presentationContextProvider = self
        authorizationController = controller
        controller.performRequests(options: .preferImmediatelyAvailableCredentials)
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        webView.window ?? NSWindow()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        record("App credential request completed; credential contents discarded")
        authorizationController = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        record("App credential request failed: \((error as NSError).domain) \((error as NSError).code)")
        authorizationController = nil
    }

    func chooseExtension() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an unpacked extension containing manifest.json. Test permissions apply only to localhost."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await loadExtension(url) }
    }

    func loadExtension(_ url: URL) async {
        guard extensionContext == nil else { return }
        do {
            record("Extension parsing started")
            let ext = try await WKWebExtension(resourceBaseURL: url)
            record("Extension parsed: \(ext.displayName ?? "Unnamed") \(ext.version ?? "Unknown version")")
            for error in ext.errors { record("Extension parse issue: \(error.localizedDescription)") }
            let context = WKWebExtensionContext(for: ext)
            // The isolated probe grants requested API permissions, but host access is confined to its fixture.
            for permission in ext.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
            let fixture = try WKWebExtension.MatchPattern(string: "http://localhost/*")
            context.setPermissionStatus(.grantedExplicitly, for: fixture)
            try extensionController.load(context)
            extensionContext = context
            extensionLoaded = true
            record("Extension context loaded; this does not prove AutoFill works")
        } catch {
            record("Extension load failed: \(error.localizedDescription)")
        }
    }

    func showExtension() {
        guard let context = extensionContext, let popup = context.action(for: self)?.popupWebView else {
            record("Extension popup unavailable")
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Extension Probe"
        window.isReleasedWhenClosed = false
        window.contentView = popup
        window.center()
        window.makeKeyAndOrderFront(nil)
        popupWindow = window
    }

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { [self] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { self }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }

    func webExtensionController(_ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort,
                                for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        nativeConnectionObserved = true
        record("Native connection requested: \(port.applicationIdentifier ?? "unspecified")")
        // No private Apple helper protocol or native-host execution is implemented in this probe.
        completionHandler(NSError(domain: "PasswordProbe.NativeMessaging", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "No public Apple Passwords host adapter is configured in this probe."]))
        record("Native connection declined by probe; not an Apple authorization decision")
    }

    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any,
                                toApplicationWithIdentifier applicationIdentifier: String?, for context: WKWebExtensionContext,
                                replyHandler: @escaping (Any?, Error?) -> Void) {
        record("Native one-shot message requested; payload not logged")
        replyHandler(nil, NSError(domain: "PasswordProbe.NativeMessaging", code: 1))
    }
}
