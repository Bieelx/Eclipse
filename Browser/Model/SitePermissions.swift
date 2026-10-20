import Foundation
import Observation
import WebKit

enum MediaDevice: String, CaseIterable { case camera, microphone }

enum SiteDecision: String { case ask, allow, deny }

/// Per-host camera/microphone, JavaScript and zoom choices, persisted in UserDefaults. A host only
/// stores what differs from the browser-wide default, so changing a default moves every other site.
@Observable
final class SitePermissions {
    static let shared = SitePermissions()

    /// Common browser zoom steps; ⌘+/⌘- and the popover's −/+ walk these.
    static let zoomSteps = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    private static let mediaKey = "siteMedia", zoomKey = "siteZoom", requestedKey = "siteMediaRequested", javaScriptKey = "siteJavaScript"

    /// host → device → decision raw value; hosts with only "ask" are dropped.
    private var media: [String: [String: String]]
    private var zooms: [String: Double]
    /// host → JavaScript allowed, when it differs from the browser-wide setting.
    private var javaScript: [String: Bool]
    /// host → devices the site has ever asked for; only those get a row in site settings.
    private var requested: [String: [String]]
    /// host → notifications allowed (true) or blocked (false); absent = ask.
    private var notifications: [String: Bool] = [:]

    /// Host lists are browsing history, so they live in an encrypted file rather than plain UserDefaults.
    private struct Stored: Codable {
        var media: [String: [String: String]], zooms: [String: Double], javaScript: [String: Bool], requested: [String: [String]]
        var notifications: [String: Bool]? // added later; older files lack it
    }

    private static var file: URL { SessionFile.url.deletingLastPathComponent().appending(path: "SitePermissions.bin") }

    private init() {
        if let data = SecureStorage.read(Self.file), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            (media, zooms, javaScript, requested) = (stored.media, stored.zooms, stored.javaScript, stored.requested)
            notifications = stored.notifications ?? [:]
            return
        }
        // One-time move out of the UserDefaults plist used before encryption.
        let defaults = UserDefaults.standard
        requested = defaults.dictionary(forKey: Self.requestedKey) as? [String: [String]] ?? [:]
        media = defaults.dictionary(forKey: Self.mediaKey) as? [String: [String: String]] ?? [:]
        zooms = defaults.dictionary(forKey: Self.zoomKey) as? [String: Double] ?? [:]
        javaScript = defaults.dictionary(forKey: Self.javaScriptKey) as? [String: Bool] ?? [:]
        if persist(), !SecureStorage.isTestRun {
            [Self.requestedKey, Self.mediaKey, Self.zoomKey, Self.javaScriptKey].forEach(defaults.removeObject(forKey:))
        }
    }

    /// False when the file couldn't be written (keychain locked): an existing file is then left untouched.
    @discardableResult private func persist() -> Bool {
        let stored = Stored(media: media, zooms: zooms, javaScript: javaScript, requested: requested, notifications: notifications)
        do {
            try SecureStorage.write(try JSONEncoder().encode(stored), to: Self.file)
            return true
        } catch {
            NSLog("%@", "Saving site settings failed: \(error)")
            return false
        }
    }

    /// Settings key for a page: lowercased host of http(s) URLs only.
    static func host(of url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url.host()?.lowercased()
    }

    // MARK: Camera and microphone

    static func defaultKey(_ device: MediaDevice) -> String { "settings.default.\(device.rawValue)" }

    /// What a site gets without its own choice (Settings › Websites).
    static func defaultDecision(_ device: MediaDevice) -> SiteDecision {
        UserDefaults.standard.string(forKey: defaultKey(device)).flatMap(SiteDecision.init(rawValue:)) ?? .ask
    }

    func decision(_ device: MediaDevice, for host: String) -> SiteDecision {
        media[host]?[device.rawValue].flatMap(SiteDecision.init(rawValue:)) ?? Self.defaultDecision(device)
    }

    func set(_ decision: SiteDecision, _ device: MediaDevice, for host: String) {
        var entry = media[host] ?? [:]
        entry[device.rawValue] = decision == Self.defaultDecision(device) ? nil : decision.rawValue
        media[host] = entry.isEmpty ? nil : entry
        persist()
    }

    /// A site that never asked for a device doesn't need a switch for it.
    func hasRequested(_ device: MediaDevice, host: String) -> Bool {
        requested[host]?.contains(device.rawValue) == true || media[host]?[device.rawValue] != nil
    }

    /// Any stored deny wins; all stored allows grant; anything else lets WebKit ask.
    func permission(for type: WKMediaCaptureType, host: String) -> WKPermissionDecision {
        let devices: [MediaDevice] = switch type {
        case .camera: [.camera]
        case .microphone: [.microphone]
        case .cameraAndMicrophone: [.camera, .microphone]
        @unknown default: []
        }
        let known = Set(requested[host] ?? [])
        if !known.isSuperset(of: devices.map(\.rawValue)) {
            requested[host] = Array(known.union(devices.map(\.rawValue))).sorted()
            persist()
        }
        let decisions = devices.map { decision($0, for: host) }
        if decisions.isEmpty { return .prompt }
        if decisions.contains(.deny) { return .deny }
        return decisions.allSatisfy { $0 == .allow } ? .grant : .prompt
    }

    // MARK: Zoom

    func zoom(for host: String) -> Double { zooms[host] ?? BrowserSettings.defaultZoom }

    func setZoom(_ zoom: Double, for host: String) {
        zooms[host] = abs(zoom - BrowserSettings.defaultZoom) < 0.001 ? nil : zoom
        persist()
    }

    /// Next zoom step above (`direction` > 0) or below the current value, clamped to the ends.
    static func step(from zoom: Double, by direction: Int) -> Double {
        direction > 0
            ? zoomSteps.first { $0 > zoom + 0.001 } ?? zoomSteps[zoomSteps.count - 1]
            : zoomSteps.last { $0 < zoom - 0.001 } ?? zoomSteps[0]
    }

    /// Puts the stored zoom on a web view for its current host (the default for other pages).
    func applyZoom(to webView: WKWebView) {
        let zoom = Self.host(of: webView.url).map(zoom(for:)) ?? BrowserSettings.defaultZoom
        if webView.pageZoom != zoom { webView.pageZoom = zoom }
    }

    // MARK: JavaScript

    func allowsJavaScript(_ host: String?) -> Bool {
        host.flatMap { javaScript[$0] } ?? BrowserSettings.javaScript
    }

    func setJavaScript(_ allowed: Bool, for host: String) {
        javaScript[host] = allowed == BrowserSettings.javaScript ? nil : allowed
        persist()
    }

    // MARK: Notifications

    func notificationDecision(for host: String) -> SiteDecision {
        notifications[host].map { $0 ? .allow : .deny } ?? .ask
    }

    func setNotifications(_ decision: SiteDecision, for host: String) {
        notifications[host] = decision == .ask ? nil : decision == .allow
        persist()
    }

    // MARK: Exceptions

    struct Exception: Identifiable, Hashable {
        enum Kind: Hashable { case media(MediaDevice), javaScript, zoom, notifications }
        let host: String
        let kind: Kind
        let value: String
        var id: String { "\(host)-\(kind)" }
    }

    /// Every per-site choice that differs from the defaults, for Settings › Websites.
    var exceptions: [Exception] {
        var list: [Exception] = []
        for (host, entry) in media {
            for device in MediaDevice.allCases {
                if let raw = entry[device.rawValue] { list.append(.init(host: host, kind: .media(device), value: raw)) }
            }
        }
        for (host, allowed) in javaScript { list.append(.init(host: host, kind: .javaScript, value: allowed ? "allow" : "deny")) }
        for (host, allowed) in notifications { list.append(.init(host: host, kind: .notifications, value: allowed ? "allow" : "deny")) }
        for (host, zoom) in zooms { list.append(.init(host: host, kind: .zoom, value: zoom.formatted(.percent.precision(.fractionLength(0))))) }
        return list.sorted { ($0.host, $0.id) < ($1.host, $1.id) }
    }

    func remove(_ exception: Exception) {
        switch exception.kind {
        case .media(let device): set(Self.defaultDecision(device), device, for: exception.host)
        case .javaScript: setJavaScript(BrowserSettings.javaScript, for: exception.host)
        case .zoom: setZoom(BrowserSettings.defaultZoom, for: exception.host)
        case .notifications: setNotifications(.ask, for: exception.host)
        }
    }
}

extension BrowserStore {
    /// Live web views on `host` across every Space, so per-host settings apply to all of them.
    func webViews(host: String) -> [WKWebView] {
        spaces.flatMap(\.allTabs).compactMap(\.webView).filter { SitePermissions.host(of: $0.url) == host }
    }

    /// Stores `zoom` for `host` and applies it to every open page on that host.
    func setZoom(_ zoom: Double, host: String) {
        SitePermissions.shared.setZoom(zoom, for: host)
        webViews(host: host).forEach { $0.pageZoom = zoom }
    }

    /// Steps the selected tab's zoom (0 resets) and remembers it for its host.
    func stepZoom(_ direction: Int) {
        guard let webView = selectedTab?.webView else { return }
        let zoom = direction == 0 ? BrowserSettings.defaultZoom : SitePermissions.step(from: webView.pageZoom, by: direction)
        if let host = SitePermissions.host(of: webView.url) { setZoom(zoom, host: host) } else { webView.pageZoom = zoom }
    }
}
