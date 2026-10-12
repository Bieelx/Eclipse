import Foundation
import Observation
import WebKit

enum MediaDevice: String, CaseIterable { case camera, microphone }

enum SiteDecision: String { case ask, allow, deny }

/// Per-host camera/microphone decisions and page zoom, persisted in UserDefaults.
@Observable
final class SitePermissions {
    static let shared = SitePermissions()

    /// Common browser zoom steps; ⌘+/⌘- and the popover's −/+ walk these.
    static let zoomSteps = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    private static let mediaKey = "siteMedia", zoomKey = "siteZoom"

    /// host → device → decision raw value; hosts with only "ask" are dropped.
    private var media: [String: [String: String]]
    private var zooms: [String: Double]

    private init() {
        let defaults = UserDefaults.standard
        media = defaults.dictionary(forKey: Self.mediaKey) as? [String: [String: String]] ?? [:]
        zooms = defaults.dictionary(forKey: Self.zoomKey) as? [String: Double] ?? [:]
    }

    /// Settings key for a page: lowercased host of http(s) URLs only.
    static func host(of url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url.host()?.lowercased()
    }

    // MARK: Camera and microphone

    func decision(_ device: MediaDevice, for host: String) -> SiteDecision {
        media[host]?[device.rawValue].flatMap(SiteDecision.init(rawValue:)) ?? .ask
    }

    func set(_ decision: SiteDecision, _ device: MediaDevice, for host: String) {
        var entry = media[host] ?? [:]
        entry[device.rawValue] = decision == .ask ? nil : decision.rawValue
        media[host] = entry.isEmpty ? nil : entry
        UserDefaults.standard.set(media, forKey: Self.mediaKey)
    }

    /// Any stored deny wins; all stored allows grant; anything else lets WebKit ask.
    func permission(for type: WKMediaCaptureType, host: String) -> WKPermissionDecision {
        let devices: [MediaDevice] = switch type {
        case .camera: [.camera]
        case .microphone: [.microphone]
        case .cameraAndMicrophone: [.camera, .microphone]
        @unknown default: []
        }
        let decisions = devices.map { decision($0, for: host) }
        if decisions.isEmpty { return .prompt }
        if decisions.contains(.deny) { return .deny }
        return decisions.allSatisfy { $0 == .allow } ? .grant : .prompt
    }

    // MARK: Zoom

    func zoom(for host: String) -> Double { zooms[host] ?? 1 }

    func setZoom(_ zoom: Double, for host: String) {
        zooms[host] = abs(zoom - 1) < 0.001 ? nil : zoom
        UserDefaults.standard.set(zooms, forKey: Self.zoomKey)
    }

    /// Next zoom step above (`direction` > 0) or below the current value, clamped to the ends.
    static func step(from zoom: Double, by direction: Int) -> Double {
        direction > 0
            ? zoomSteps.first { $0 > zoom + 0.001 } ?? zoomSteps[zoomSteps.count - 1]
            : zoomSteps.last { $0 < zoom - 0.001 } ?? zoomSteps[0]
    }

    /// Puts the stored zoom on a web view for its current host.
    func applyZoom(to webView: WKWebView) {
        guard let host = Self.host(of: webView.url) else { return }
        let zoom = zoom(for: host)
        if webView.pageZoom != zoom { webView.pageZoom = zoom }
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
        let zoom = direction == 0 ? 1 : SitePermissions.step(from: webView.pageZoom, by: direction)
        if let host = SitePermissions.host(of: webView.url) { setZoom(zoom, host: host) } else { webView.pageZoom = zoom }
    }
}
