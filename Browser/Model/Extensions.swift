import AppKit
import CryptoKit
import Observation
import WebKit

nonisolated enum ExtensionSource: String, Codable {
    case chromeWebStore, firefoxAddons, file

    var label: String {
        switch self {
        case .chromeWebStore: "Chrome Web Store"
        case .firefoxAddons: "Firefox Add-ons"
        case .file: String(localized: "File")
        }
    }
}

/// What survives a relaunch: which extensions exist, whether they run, and what the user granted.
nonisolated struct ExtensionRecord: Codable, Equatable {
    var id: String
    var name: String
    var source: ExtensionSource
    var enabled: Bool
    var grantedPermissions: [String]
    var grantedMatchPatterns: [String]
}

/// `extensions.json` plus one unpacked folder per extension, next to the session file.
nonisolated enum ExtensionList {
    static var root: URL { SessionFile.url.deletingLastPathComponent() }
    static var url: URL { root.appending(path: "extensions.json") }
    static var folder: URL { root.appending(path: "Extensions", directoryHint: .isDirectory) }

    static func directory(for id: String) -> URL { folder.appending(path: id, directoryHint: .isDirectory) }

    static func load() -> [ExtensionRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ExtensionRecord].self, from: data)) ?? []
    }

    static func write(_ records: [ExtensionRecord]) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(records).write(to: url, options: .atomic)
        } catch {
            NSLog("%@", "Saving extension list failed: \(error)")
        }
    }
}

/// One installed extension: its record plus WebKit's objects while it is loaded.
@Observable
final class InstalledExtension: Identifiable {
    var record: ExtensionRecord
    var webExtension: WKWebExtension?
    var context: WKWebExtensionContext?
    /// Load failures and WebKit's runtime errors (unsupported APIs, script exceptions).
    var errors: [String] = []
    /// Bumped whenever WebKit updates the toolbar action (icon, badge, title).
    var actionRevision = 0

    init(record: ExtensionRecord) { self.record = record }

    var id: String { record.id }
    var name: String { webExtension?.displayName ?? record.name }
}

/// Chrome and Firefox extensions through WebKit's public WKWebExtension API: one controller shared
/// by every Space, our tabs and Spaces exposed as extension tabs and windows.
@Observable
final class ExtensionManager: NSObject, WKWebExtensionControllerDelegate {
    static let shared = ExtensionManager()

    private(set) var extensions: [InstalledExtension] = []
    /// Non-nil while an install runs; shown in the Extensions window.
    private(set) var busy: String?

    @ObservationIgnored let controller: WKWebExtensionController
    @ObservationIgnored private(set) weak var store: BrowserStore?
    @ObservationIgnored var tabAdapters: [UUID: ExtensionTab] = [:]
    @ObservationIgnored var windowAdapters: [UUID: ExtensionWindow] = [:]
    @ObservationIgnored var synced = SyncState()
    /// Action buttons register here so popups can anchor to the icon that was clicked.
    @ObservationIgnored private var anchors: [String: WeakView] = [:]
    @ObservationIgnored private var keyMonitor: Any?

    override init() {
        // Throwaway runs (snapshots, smoke tests) must not touch the real extension storage.
        let testRun = ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil
        let configuration: WKWebExtensionController.Configuration = testRun ? .nonPersistent() : .default()
        // Background pages and popups get the same Safari user agent as tabs: extensions that sniff
        // it (Bitwarden, 1Password) otherwise match no browser and fail to start.
        configuration.webViewConfiguration.applicationNameForUserAgent = Space.safariUserAgentSuffix
        controller = WKWebExtensionController(configuration: configuration)
        super.init()
        controller.delegate = self
    }

    // MARK: Launch

    /// Loads installed extensions once the first window is up, then starts mirroring tabs to WebKit.
    func start(_ store: BrowserStore) async {
        guard self.store == nil else { return }
        self.store = store
        trackStore()
        let center = NotificationCenter.default
        for name in [WKWebExtensionContext.permissionsWereGrantedNotification,
                     WKWebExtensionContext.grantedPermissionsWereRemovedNotification,
                     WKWebExtensionContext.permissionMatchPatternsWereGrantedNotification,
                     WKWebExtensionContext.grantedPermissionMatchPatternsWereRemovedNotification] {
            center.addObserver(self, selector: #selector(grantsChanged(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(errorsChanged(_:)),
                           name: WKWebExtensionContext.errorsDidUpdateNotification, object: nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { ExtensionManager.shared.performCommand(for: event) } ? nil : event
        }

        extensions = ExtensionList.load().map(InstalledExtension.init(record:))
        for item in extensions where item.record.enabled { await load(item) }
        #if DEBUG
        await installFromEnvironment()
        #endif
        reloadTabsMissingContent()
        writeDebugReport()
    }

    /// Pages restored at launch started loading before their extensions did; reload the ones
    /// that should have had content scripts, once.
    private func reloadTabsMissingContent() {
        let contexts = extensions.compactMap(\.context)
        guard let store, !contexts.isEmpty else { return }
        for tab in store.spaces.flatMap(\.allTabs) {
            guard let webView = tab.webView, let url = webView.url,
                  contexts.contains(where: { $0.hasInjectedContent(for: url) }) else { continue }
            webView.reload()
        }
    }

    // MARK: Loading

    private func load(_ item: InstalledExtension) async {
        do {
            Self.addCompatScript(to: ExtensionList.directory(for: item.id))
            let webExtension = try await WKWebExtension(resourceBaseURL: ExtensionList.directory(for: item.id))
            let context = WKWebExtensionContext(for: webExtension)
            // Stable identity across launches: storage and extension-page origins are keyed on these.
            context.uniqueIdentifier = item.id
            context.baseURL = Self.baseURL(for: item.id)
            #if DEBUG
            context.isInspectable = true
            #endif
            for permission in item.record.grantedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: permission))
            }
            for string in item.record.grantedMatchPatterns {
                if let pattern = try? WKWebExtension.MatchPattern(string: string) {
                    context.setPermissionStatus(.grantedExplicitly, for: pattern)
                }
            }
            try controller.load(context)
            item.webExtension = webExtension
            item.context = context
            item.errors = (webExtension.errors + context.errors).map(\.localizedDescription)
            item.errors.forEach { NSLog("%@", "Extension \(item.id): \($0)") }
        } catch {
            item.errors = ["Could not load: \(error.localizedDescription)"]
            NSLog("%@", "Extension \(item.id) failed to load: \(error)")
        }
    }

    /// WebKit lacks the `notifications` API and some events (`webNavigation.onCreatedNavigationTarget`…);
    /// background scripts that subscribe to them at startup (1Password) die there. Runs a script before
    /// the extension's own background that gives them inert stand-ins, without editing its files.
    nonisolated static func addCompatScript(to folder: URL) {
        let manifestURL = folder.appending(path: "manifest.json")
        let compat = "eclipse-compat.js", entry = "eclipse-background.js"
        guard let data = try? Data(contentsOf: manifestURL),
              var manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var background = manifest["background"] as? [String: Any] else { return }
        // Pages (`background.page`) aren't covered: they'd need their HTML edited.
        guard background["service_worker"] is String || background["scripts"] is [String] else { return }
        let script = """
            // Added by Eclipse: inert stand-ins for APIs WebKit lacks, so background scripts keep running.
            (() => {
              const api = globalThis.browser ?? globalThis.chrome;
              if (!api) return;
              const event = () => ({ addListener() {}, removeListener() {}, hasListener() { return false; } });
              const events = {
                webNavigation: ["onCreatedNavigationTarget", "onHistoryStateUpdated", "onReferenceFragmentUpdated",
                                "onTabReplaced", "onErrorOccurred"],
                runtime: ["onSuspend", "onSuspendCanceled", "onUpdateAvailable", "onMessageExternal", "onConnectExternal"],
                tabs: ["onReplaced"],
                windows: ["onFocusChanged"],
              };
              // WebKit's namespace objects can't be changed, so the extension gets proxies with the
              // missing members added; functions stay bound to WebKit's real objects.
              const wrap = (target, added) => new Proxy(target, {
                get: (object, key) => {
                  if (key in added) return added[key];
                  const value = Reflect.get(object, key);
                  return typeof value === "function" ? value.bind(object) : value;
                },
              });
              const overrides = {};
              for (const [space, names] of Object.entries(events)) {
                const missing = names.filter(name => api[space] && !api[space][name]);
                if (missing.length) overrides[space] = wrap(api[space], Object.fromEntries(missing.map(name => [name, event()])));
              }
              const done = (value, callback) => { callback?.(value); return Promise.resolve(value); };
              if (api.storage && !api.storage.managed) {
                // No enterprise policy here: managed storage is always empty.
                const managed = { get: (keys, callback) => done({}, typeof keys === "function" ? keys : callback), onChanged: event() };
                overrides.storage = wrap(api.storage, { managed });
              }
              if (!api.notifications) {
                let next = 0;
                // ponytail: notifications are silently dropped; map them to UNUserNotificationCenter if one matters.
                overrides.notifications = {
                  create(id, options, callback) {
                    if (typeof id !== "string") { callback = options; id = `eclipse-${++next}`; }
                    return done(id, callback);
                  },
                  update: (id, options, callback) => done(false, callback),
                  clear: (id, callback) => done(false, callback),
                  getAll: callback => done({}, callback),
                  getPermissionLevel: callback => done("denied", callback),
                  onClicked: event(), onButtonClicked: event(), onClosed: event(), onShowSettings: event(),
                  onPermissionLevelChanged: event(),
                };
              }
              if (!Object.keys(overrides).length) return;
              for (const name of ["chrome", "browser"]) {
                if (!globalThis[name]) continue;
                try { Object.defineProperty(globalThis, name, { value: wrap(globalThis[name], overrides), configurable: true, writable: true }); } catch {}
              }
            })();

            """
        do {
            // Rewritten on every load, so updates to the stand-ins reach installed extensions.
            try Data(script.utf8).write(to: folder.appending(path: compat), options: .atomic)
            if let worker = background["service_worker"] as? String, worker != entry {
                let path = String(decoding: try JSONSerialization.data(withJSONObject: "/" + worker, options: .fragmentsAllowed), as: UTF8.self)
                // Module imports run in order, so the stand-ins exist before the extension's code does.
                let wrapper = background["type"] as? String == "module"
                    ? "import \"/\(compat)\";\nimport \(path);\n"
                    : "importScripts(\"/\(compat)\", \(path));\n"
                try Data(wrapper.utf8).write(to: folder.appending(path: entry), options: .atomic)
                background["service_worker"] = entry
            } else if let scripts = background["scripts"] as? [String], scripts.first != compat {
                background["scripts"] = [compat] + scripts
            } else {
                return
            }
            manifest["background"] = background
            try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
                .write(to: manifestURL, options: .atomic)
        } catch {
            NSLog("%@", "Adding the extension compatibility script failed: \(error)")
        }
    }

    private func unload(_ item: InstalledExtension) {
        if let context = item.context { try? controller.unload(context) }
        item.context = nil
        item.webExtension = nil
    }

    /// `webkit-extension://<host>/`: Chrome IDs are valid hosts as they are; anything else is hashed.
    private static func baseURL(for id: String) -> URL {
        let host = id.wholeMatch(of: /[a-p]{32}/) != nil ? id
            : SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return URL(string: "webkit-extension://\(host)/")!
    }

    /// Extension pages (options, dashboards) must load in the extension's own configuration.
    func webViewConfiguration(for url: URL?) -> WKWebViewConfiguration? {
        guard let url, url.scheme == "webkit-extension" else { return nil }
        return controller.extensionContext(for: url)?.webViewConfiguration
    }

    func item(for context: WKWebExtensionContext) -> InstalledExtension? {
        extensions.first { $0.context === context }
    }

    // MARK: Management

    func setEnabled(_ item: InstalledExtension, _ enabled: Bool) async {
        guard item.record.enabled != enabled else { return }
        item.record.enabled = enabled
        saveList()
        if enabled { await load(item) } else { unload(item) }
    }

    func remove(_ item: InstalledExtension) async {
        if let context = item.context,
           let data = await controller.dataRecord(ofTypes: WKWebExtensionController.allExtensionDataTypes, for: context) {
            await controller.removeData(ofTypes: WKWebExtensionController.allExtensionDataTypes, from: [data])
        }
        unload(item)
        try? FileManager.default.removeItem(at: ExtensionList.directory(for: item.id))
        extensions.removeAll { $0 === item }
        saveList()
    }

    func openOptions(_ item: InstalledExtension) {
        guard let url = item.context?.optionsPageURL else { return }
        openTab(url, select: true)
    }

    private func saveList() { ExtensionList.write(extensions.map(\.record)) }

    // MARK: Installing

    /// Installs a folder, .zip, .crx or .xpi, or a Chrome Web Store / addons.mozilla.org link or ID.
    func install(_ input: String, confirm: Bool = true) async {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = "Installing…"
        defer { busy = nil }
        do {
            let staging = ExtensionList.folder.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let package: URL, id: String?, source: ExtensionSource
            if input.hasPrefix("/") || input.hasPrefix("~") || input.hasPrefix("file:") {
                package = input.hasPrefix("file:") ? URL(string: input)! : URL(filePath: (input as NSString).expandingTildeInPath)
                (id, source) = (nil, .file)
            } else if let reference = ExtensionStore.Reference(input) {
                busy = "Downloading…"
                (package, id, source) = try await ExtensionStore.download(reference, into: staging)
            } else {
                throw ExtensionError("“\(input)” is not a Chrome Web Store or Firefox Add-ons link, nor an extension file.")
            }
            busy = "Unpacking…"
            try await install(package: package, id: id, source: source, staging: staging, confirm: confirm)
        } catch is CancellationError {
        } catch {
            NSLog("%@", "Extension install failed: \(error)")
            if confirm {
                let alert = NSAlert()
                alert.messageText = String(localized: "Couldn’t install the extension")
                alert.informativeText = error.localizedDescription
                _ = await present(alert)
            }
        }
    }

    private func install(package: URL, id knownID: String?, source: ExtensionSource,
                         staging: URL, confirm: Bool) async throws {
        let root = try await ExtensionArchive.unpack(package, into: staging.appending(path: "unpacked"))
        let parsed = try await WKWebExtension(resourceBaseURL: root)
        let manifest = parsed.manifest
        let id = knownID ?? Self.identifier(manifest: manifest, name: parsed.displayName)
        let source = source == .file && Self.geckoID(manifest) != nil ? .firefoxAddons : source
        if confirm, Self.needsBlockingWebRequest(manifest), !(await confirmUnsupported(parsed)) { throw CancellationError() }
        if confirm, !(await confirmInstall(parsed)) { throw CancellationError() }

        let existing = extensions.first { $0.id == id }
        if let existing { unload(existing) }
        let target = ExtensionList.directory(for: id)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: root, to: target)

        let record = ExtensionRecord(
            id: id, name: parsed.displayName ?? id, source: source, enabled: true,
            grantedPermissions: parsed.requestedPermissions.map(\.rawValue).sorted(),
            grantedMatchPatterns: parsed.allRequestedMatchPatterns.map(\.string).sorted())
        let item = existing ?? InstalledExtension(record: record)
        item.record = record
        if existing == nil { extensions.append(item) }
        saveList()
        await load(item)
        writeDebugReport()
    }

    /// Classic (MV2) blockers filter requests through blocking `webRequest`, which WebKit doesn't
    /// implement (Safari doesn't either), so they load but cannot block.
    nonisolated static func needsBlockingWebRequest(_ manifest: [String: Any]) -> Bool {
        (manifest["permissions"] as? [String] ?? []).contains("webRequestBlocking")
    }

    private func confirmUnsupported(_ parsed: WKWebExtension) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "“\(parsed.displayName ?? String(localized: "This extension"))” won’t fully work here")
        alert.informativeText = String(localized: """
            It blocks content through the old blocking webRequest API, which WebKit (and Safari) don’t \
            support. It will load but mostly fail. For uBlock Origin, install “uBlock Origin Lite” from \
            the Chrome Web Store instead: it uses the API WebKit supports.
            """)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Install Anyway"))
        return await present(alert) == .alertSecondButtonReturn
    }

    /// Chrome's ID when the manifest carries its public key, else Firefox's add-on ID, else the name.
    private static func identifier(manifest: [String: Any], name: String?) -> String {
        if let key = manifest["key"] as? String, let der = Data(base64Encoded: key) {
            // Chrome: first 16 bytes of SHA-256(public key), hex digits mapped 0-f → a-p.
            let a = UInt8(ascii: "a")
            return String(decoding: SHA256.hash(data: der).prefix(16).flatMap { [a + ($0 >> 4), a + ($0 & 0xF)] }, as: UTF8.self)
        }
        let raw = geckoID(manifest) ?? name ?? UUID().uuidString
        return sanitize(raw)
    }

    nonisolated static func geckoID(_ manifest: [String: Any]) -> String? {
        let settings = (manifest["browser_specific_settings"] ?? manifest["applications"]) as? [String: Any]
        return (settings?["gecko"] as? [String: Any])?["id"] as? String
    }

    /// A safe single path component: letters, digits, `.`, `_`, `@`, `-`.
    nonisolated static func sanitize(_ raw: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._@-")
        let cleaned = String(raw.map { allowed.contains($0) ? $0 : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        return cleaned.isEmpty ? UUID().uuidString : String(cleaned.prefix(80))
    }

    private func confirmInstall(_ ext: WKWebExtension) async -> Bool {
        let permissions = ext.requestedPermissions.map(\.rawValue).sorted()
        let sites = ext.allRequestedMatchPatterns.map(\.string).sorted()
        var text = ""
        if !permissions.isEmpty { text += String(localized: "Permissions: ") + permissions.joined(separator: ", ") + "\n\n" }
        if !sites.isEmpty { text += String(localized: "Sites: ") + sites.joined(separator: ", ") + "\n\n" }
        if !ext.errors.isEmpty { text += String(localized: "Warnings:\n") + ext.errors.map { "• " + $0.localizedDescription }.joined(separator: "\n") }
        let alert = NSAlert()
        alert.messageText = String(localized: "Install “\(ext.displayName ?? String(localized: "extension"))” \(ext.displayVersion ?? ext.version ?? "")?")
        alert.informativeText = text.isEmpty ? String(localized: "It requests no permissions.") : text.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.addButton(withTitle: String(localized: "Install"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return await present(alert) == .alertFirstButtonReturn
    }

    /// As a sheet on the key window when there is one, else app-modal.
    private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil {
            return await alert.beginSheetModal(for: window)
        }
        return alert.runModal()
    }

    func chooseFileToInstall() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose an extension folder, or a .zip, .crx or .xpi file.")
        panel.prompt = String(localized: "Install")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await install(url.path) }
    }

    func askForStoreLink() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Install from Store")
        alert.informativeText = String(localized: "Paste a Chrome Web Store or addons.mozilla.org link, or an extension ID.")
        let field = NSTextField(string: "")
        field.placeholderString = "https://chromewebstore.google.com/detail/…"
        field.frame.size.width = 340
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Install"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        Task {
            guard await present(alert) == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
            await install(field.stringValue)
        }
    }

    // MARK: Actions

    func action(for item: InstalledExtension, tab: BrowserTab?) -> WKWebExtension.Action? {
        item.context?.action(for: tab.map(adapter(for:)))
    }

    /// WebKit answers with `presentActionPopup` when the action has a popup.
    func performAction(_ item: InstalledExtension, tab: BrowserTab?) {
        item.context?.performAction(for: tab.map(adapter(for:)))
    }

    func registerAnchor(_ view: NSView, for id: String) { anchors[id] = WeakView(view: view) }

    private func performCommand(for event: NSEvent) -> Bool {
        extensions.contains { $0.context?.performCommand(for: event) ?? false }
    }

    // MARK: Notifications

    /// Runtime grants (optional permissions, revocations) are saved; temporary ones (activeTab) are not.
    @objc private func grantsChanged(_ note: Notification) {
        guard let context = note.object as? WKWebExtensionContext, let item = item(for: context) else { return }
        item.record.grantedPermissions = context.grantedPermissions.filter { $0.value == .distantFuture }.keys.map(\.rawValue).sorted()
        item.record.grantedMatchPatterns = context.grantedPermissionMatchPatterns.filter { $0.value == .distantFuture }.keys.map(\.string).sorted()
        saveList()
    }

    @objc private func errorsChanged(_ note: Notification) {
        guard let context = note.object as? WKWebExtensionContext, let item = item(for: context) else { return }
        let errors = (context.webExtension.errors + context.errors).map(\.localizedDescription)
        for error in errors where !item.errors.contains(error) { NSLog("%@", "Extension \(item.id): \(error)") }
        item.errors = errors
        writeDebugReport()
    }

    // MARK: Tabs

    @discardableResult
    func openTab(_ url: URL?, in space: Space? = nil, pinned: Bool = false, after parent: BrowserTab? = nil,
                 select: Bool) -> BrowserTab? {
        guard let store else { return nil }
        let tab = BrowserTab(url: url)
        tab.openerID = parent?.id
        let space = space ?? store.activeSpace
        if pinned {
            space.pinnedTabs.append(tab)
        } else if let parent, store.space(of: parent) === space {
            store.insert(tab, after: parent, select: false)
        } else {
            space.tabs.insert(tab, at: 0)
        }
        if select { store.select(tab) }
        syncNow()
        return tab
    }

    var browserWindow: NSWindow? {
        store?.selectedTab?.webView?.window ?? NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
            ?? NSApp.mainWindow
    }

    // MARK: WKWebExtensionControllerDelegate

    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        guard let store else { return [] }
        // Most recently focused first: the active Space leads.
        let spaces = [store.activeSpace] + store.spaces.filter { $0.id != store.activeSpaceID }
        return spaces.map(window(for:))
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        store.map { window(for: $0.activeSpace) }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        let space = (configuration.window as? ExtensionWindow)?.space
        let parent = (configuration.parentTab as? ExtensionTab)?.tab
        let tab = openTab(configuration.url, in: space, pinned: configuration.shouldBePinned, after: parent,
                          select: configuration.shouldBeActive)
        completionHandler(tab.map(adapter(for:)), tab == nil ? ExtensionError("No browser window") : nil)
    }

    /// No extra windows: the requested pages open as tabs in the current Space.
    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        guard let store else { return completionHandler(nil, ExtensionError("No browser window")) }
        let urls = configuration.tabURLs.isEmpty && configuration.tabs.isEmpty ? [nil] : configuration.tabURLs.map(Optional.some)
        for (i, url) in urls.enumerated().reversed() { openTab(url, select: i == 0) }
        for tab in configuration.tabs.compactMap({ ($0 as? ExtensionTab)?.tab }) { store.select(tab) }
        completionHandler(window(for: store.activeSpace), nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        guard let url = extensionContext.optionsPageURL else { return completionHandler(ExtensionError("No options page")) }
        openTab(url, select: true)
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        let list = permissions.map(\.rawValue).sorted().joined(separator: ", ")
        Task {
            let allowed = await askPermission(extensionContext, list)
            completionHandler(allowed ? permissions : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        let list = Set(urls.compactMap { $0.host() }).sorted().joined(separator: ", ")
        Task {
            let allowed = await askPermission(extensionContext, list)
            completionHandler(allowed ? urls : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        let list = matchPatterns.map(\.string).sorted().joined(separator: ", ")
        Task {
            let allowed = await askPermission(extensionContext, list)
            completionHandler(allowed ? matchPatterns : [], nil)
        }
    }

    private func askPermission(_ context: WKWebExtensionContext, _ list: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(context.webExtension.displayName ?? String(localized: "An extension"))” wants additional access")
        alert.informativeText = list
        alert.addButton(withTitle: String(localized: "Allow"))
        alert.addButton(withTitle: String(localized: "Don’t Allow"))
        return await present(alert) == .alertFirstButtonReturn
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        item(for: context)?.actionRevision += 1
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let popover = action.popupPopover else { return completionHandler(ExtensionError("No popup")) }
        if let id = item(for: context)?.id, let anchor = anchors[id]?.view, anchor.window != nil {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        } else if let view = browserWindow?.contentView {
            // Opened by a shortcut or by the extension itself: hang it from the top of the window.
            popover.show(relativeTo: CGRect(x: view.bounds.midX, y: view.bounds.maxY - 8, width: 1, height: 1),
                         of: view, preferredEdge: .minY)
        } else {
            return completionHandler(ExtensionError("No window to show the popup in"))
        }
        completionHandler(nil)
    }

    // Native messaging needs a host app protocol we don't have.

    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any,
                                toApplicationWithIdentifier applicationIdentifier: String?, for extensionContext: WKWebExtensionContext,
                                replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        replyHandler(nil, ExtensionError("Native messaging is not supported"))
    }

    func webExtensionController(_ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort,
                                for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        completionHandler(ExtensionError("Native messaging is not supported"))
    }

    // MARK: Debug

    /// `BROWSER_INSTALL_EXTENSION="<path or store link>;…"` installs without asking (Debug builds only).
    #if DEBUG
    private func installFromEnvironment() async {
        guard let list = ProcessInfo.processInfo.environment["BROWSER_INSTALL_EXTENSION"] else { return }
        for input in list.split(separator: ";") { await install(String(input), confirm: false) }
    }
    #endif

    /// `BROWSER_EXTENSION_REPORT=/path`: each extension's load state and WebKit errors, rewritten on change.
    private func writeDebugReport() {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["BROWSER_EXTENSION_REPORT"] else { return }
        let text = extensions.map { item in
            let version = item.webExtension?.version ?? "?"
            let header = "\(item.id) \(item.name) \(version) loaded=\(item.context?.isLoaded ?? false) manifest=\(item.webExtension?.manifestVersion ?? 0)"
            return ([header] + item.errors.map { "  error: \($0)" }).joined(separator: "\n")
        }.joined(separator: "\n")
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
        #endif
    }
}

struct WeakView { weak var view: NSView? }

nonisolated struct ExtensionError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
