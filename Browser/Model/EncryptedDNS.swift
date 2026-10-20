import AppKit

/// WebKit resolves names in a system process, so a browser can't pick its own DNS. Instead Eclipse
/// writes a standard DNS-over-HTTPS configuration profile; the user installs it in System Settings
/// and it applies to the whole Mac. Installing another replaces it (same payload identifier).
enum EncryptedDNS: String, CaseIterable, Identifiable {
    case cloudflare, google, quad9, adguard, custom
    var id: String { rawValue }

    static let providerKey = "settings.dnsProvider"
    static let customURLKey = "settings.dnsCustomURL"

    var title: String {
        switch self {
        case .cloudflare: "Cloudflare (1.1.1.1)"
        case .google: "Google Public DNS"
        case .quad9: "Quad9 (blocks malware)"
        case .adguard: "AdGuard (blocks ads)"
        case .custom: "Custom DoH URL"
        }
    }

    private var server: (url: String, addresses: [String])? {
        switch self {
        case .cloudflare: ("https://cloudflare-dns.com/dns-query", ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"])
        case .google: ("https://dns.google/dns-query", ["8.8.8.8", "8.8.4.4", "2001:4860:4860::8888", "2001:4860:4860::8844"])
        case .quad9: ("https://dns.quad9.net/dns-query", ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"])
        case .adguard: ("https://dns.adguard-dns.com/dns-query", ["94.140.14.14", "94.140.15.15", "2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff"])
        case .custom: nil
        }
    }

    /// A custom server must be an https URL with a host (e.g. NextDNS's https://dns.nextdns.io/abc123).
    static func validCustomURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)),
              url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else { return nil }
        return url
    }

    func profile(customURL: String) -> Data? {
        let settings: [String: Any]
        if let server {
            settings = ["DNSProtocol": "HTTPS", "ServerURL": server.url, "ServerAddresses": server.addresses]
        } else if let url = Self.validCustomURL(customURL) {
            settings = ["DNSProtocol": "HTTPS", "ServerURL": url.absoluteString]
        } else {
            return nil
        }
        let name = String(localized: "Eclipse Encrypted DNS (\(self == .custom ? (Self.validCustomURL(customURL)?.host() ?? "") : title))")
        let payload: [String: Any] = [
            "PayloadType": "com.apple.dnsSettings.managed",
            "PayloadIdentifier": "local.browser.eclipse.dns.settings",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
            "PayloadDisplayName": name,
            "DNSSettings": settings,
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadIdentifier": "local.browser.eclipse.dns",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
            "PayloadDisplayName": name,
            "PayloadDescription": String(localized: "Sends this Mac's DNS lookups over HTTPS. Remove it in System Settings › General › Device Management."),
            "PayloadContent": [payload],
        ]
        return try? PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    /// Writes the profile and hands it to macOS, which asks the user to review it in System Settings.
    func install(customURL: String) throws {
        guard let data = profile(customURL: customURL) else { throw ExtensionError(String(localized: "Enter a valid https:// DNS server URL.")) }
        let file = FileManager.default.temporaryDirectory.appending(path: "Eclipse Encrypted DNS.mobileconfig")
        try data.write(to: file, options: .atomic)
        NSWorkspace.shared.open(file)
        Self.openDeviceManagement()
    }

    static func openDeviceManagement() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
