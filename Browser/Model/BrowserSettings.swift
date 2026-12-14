import AppKit
import UserNotifications
import WebKit

/// Browser-wide preferences (per-site ones live in SitePermissions). Each reads UserDefaults live,
/// so Settings' @AppStorage writes take effect on the next read.
enum BrowserSettings {
    static let restoreTabsKey = "settings.restoreTabs"
    static let downloadFolderKey = "settings.downloadFolder"
    static let confirmQuitKey = "settings.confirmQuit"
    static let clearDataOnQuitKey = "settings.clearDataOnQuit"
    static let javaScriptKey = "settings.javaScript"
    static let blockPopupsKey = "settings.blockPopups"
    static let autoplayKey = "settings.autoplay"
    static let defaultZoomKey = "settings.defaultZoom"
    static let minimumFontSizeKey = "settings.minimumFontSize"
    static let webInspectorKey = "settings.webInspector"
    static let cleanLinksKey = "settings.cleanLinks"
    static let autoSiteThemesKey = "settings.autoSiteThemes"
    static let preventCrossSiteTrackingKey = "settings.preventCrossSiteTracking"

    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    static var restoreTabs: Bool { bool(restoreTabsKey, true) }
    static var cleanLinks: Bool { bool(cleanLinksKey, true) }
    /// Sites with a ready-made see-through theme (YouTube, GitHub, Gemini…) use it without asking.
    static var autoSiteThemes: Bool { bool(autoSiteThemesKey, false) }
    /// WebKit's tracking prevention, Safari's "Prevent cross-site tracking". It also deletes the cookies
    /// of domains that only ever redirect (single sign-on hops), which signs some work sites out.
    static var preventCrossSiteTracking: Bool { bool(preventCrossSiteTrackingKey, true) }
    static var confirmQuit: Bool { bool(confirmQuitKey, false) }
    static var clearDataOnQuit: Bool { bool(clearDataOnQuitKey, false) }
    static var javaScript: Bool { bool(javaScriptKey, true) }
    static var blockPopups: Bool { bool(blockPopupsKey, true) }
    static var autoplay: Autoplay { Autoplay(rawValue: UserDefaults.standard.string(forKey: autoplayKey) ?? "") ?? .allow }
    static var defaultZoom: Double { UserDefaults.standard.object(forKey: defaultZoomKey) as? Double ?? 1 }
    static var minimumFontSize: Double { UserDefaults.standard.double(forKey: minimumFontSizeKey) }
    #if DEBUG
    static var webInspector: Bool { bool(webInspectorKey, true) }
    #else
    static var webInspector: Bool { bool(webInspectorKey, false) }
    #endif

    static var downloadFolder: URL {
        if let path = UserDefaults.standard.string(forKey: downloadFolderKey),
           FileManager.default.fileExists(atPath: path) { return URL(filePath: path, directoryHint: .isDirectory) }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    /// Settings that live on a Space's configuration. Preferences are shared with the Space's open
    /// pages, so those apply at once; autoplay is copied into each web view, so new tabs only.
    static func configure(_ configuration: WKWebViewConfiguration) {
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = !blockPopups
        configuration.preferences.minimumFontSize = minimumFontSize
        configuration.mediaTypesRequiringUserActionForPlayback = autoplay.mediaTypes
        // Private WebKit switch, guarded: a WebKit without it keeps tracking prevention on.
        let dataStore = configuration.websiteDataStore
        if dataStore.responds(to: NSSelectorFromString("_setResourceLoadStatisticsEnabled:")) {
            dataStore.setValue(preventCrossSiteTracking, forKey: "resourceLoadStatisticsEnabled")
        }
    }

    // MARK: Default browser

    static var isDefaultBrowser: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS asks the user to confirm; throws if they keep the current browser.
    static func makeDefaultBrowser() async throws {
        for scheme in ["http", "https"] {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
        }
    }

    // MARK: Clear on quit

    /// Every Space's cookies, cache and storage, plus the saved session cookies.
    static func clearAllWebsiteData() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers {
            await WKWebsiteDataStore(forIdentifier: id).removeData(ofTypes: types, modifiedSince: .distantPast)
            SessionCookies.forget(id, dropMirror: true)
        }
        await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
    }
}

enum Autoplay: String, CaseIterable, Identifiable {
    case allow, blockAudio, blockAll
    var id: String { rawValue }

    var title: String {
        switch self {
        case .allow: "Allow All"
        case .blockAudio: "Block Audio"
        case .blockAll: "Block All"
        }
    }

    var mediaTypes: WKAudiovisualMediaTypes {
        switch self {
        case .allow: []
        case .blockAudio: .audio
        case .blockAll: .all
        }
    }
}

extension BrowserStore {
    /// Re-applies browser-wide page settings to every Space and open page after a change.
    func applyWebSettings() {
        for space in spaces { BrowserSettings.configure(space.configuration) }
        for webView in spaces.flatMap(\.allTabs).compactMap(\.webView) {
            webView.isInspectable = BrowserSettings.webInspector
            SitePermissions.shared.applyZoom(to: webView)
        }
    }
}

/// ⌘Q confirmation and clearing website data on quit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = WebNotifications.shared
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if SecureStorage.isTestRun { return .terminateNow }
        // Only the keyboard shortcut asks, like Chrome: menu quits, logout and restart go straight through.
        if BrowserSettings.confirmQuit, NSApp.currentEvent?.type == .keyDown {
            let alert = NSAlert()
            alert.messageText = String(localized: "Quit Eclipse?")
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Don’t ask again")
            let response = alert.runModal()
            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(false, forKey: BrowserSettings.confirmQuitKey)
            }
            if response != .alertFirstButtonReturn { return .terminateCancel }
        }
        let clearData = BrowserSettings.clearDataOnQuit
        var replied = false
        func finish() {
            guard !replied else { return }
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task {
            if clearData { await BrowserSettings.clearAllWebsiteData() }
            else { await SessionCookies.flushOnQuit() }
            finish()
        }
        // Never let a stuck WebKit call keep the app from quitting.
        Task { try? await Task.sleep(for: .seconds(5)); finish() }
        return .terminateLater
    }
}
