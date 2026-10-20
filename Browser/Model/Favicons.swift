import AppKit
import CryptoKit
import WebKit

/// Tab icons keyed by host: a memory cache backed by small PNGs, so restored tabs show icons without a web view.
enum Favicons {
    private static let memory: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300 // ~1 MB of 32 px icons; the disk cache covers the rest
        return cache
    }()
    private static var inFlight: Set<String> = []

    nonisolated private static let session = URLSession(configuration: .ephemeral)
    /// Encrypted icons named by a hash of the host, so neither file names nor contents list the sites visited.
    /// Application Support, not Caches: macOS purges Caches, and pinned tabs must keep their icons.
    nonisolated static let folder: URL = {
        let fm = FileManager.default
        let folder = SessionFile.url.deletingLastPathComponent().appending(path: "Icons", directoryHint: .isDirectory)
        let old = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Browser/icons")
        if !fm.fileExists(atPath: folder.path), fm.fileExists(atPath: old.path) {
            try? fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.moveItem(at: old, to: folder)
        }
        return folder
    }()
    /// 96 px: crisp in Essentials tiles on Retina screens, still tiny on disk.
    nonisolated private static let side = 96

    /// Picks the site's own favicon the way Zen does: an SVG first (a clean, minimal mark), then the
    /// largest plain icon. Apple touch icons (full-bleed squares with a background) only when the
    /// site offers nothing better than 16 px. Always returns a string so the result is never nil.
    private static let script = """
        (() => {
          const score = l => {
            const sizes = (l.getAttribute('sizes') || '').toLowerCase();
            if (sizes.includes('any') || /svg/i.test(l.type) || /\\.svg(\\?|$)/i.test(l.href)) return 2000;
            if (/apple/i.test(l.rel)) return 20;
            return Math.max(0, ...sizes.split(/\\s+/).map(s => parseInt(s) || 0)) || 32;
          };
          const links = [...document.querySelectorAll(
            'link[rel~="icon"], link[rel~="apple-touch-icon"], link[rel~="apple-touch-icon-precomposed"]')]
            .filter(l => l.href);
          links.sort((a, b) => score(b) - score(a));
          return links.length ? links[0].href : '';
        })()
        """

    /// Memory, then disk, then the site itself over a cookieless request; never creates a web view.
    /// So restored and pinned tabs always get their icon, even when the saved copy is gone.
    static func icon(for url: URL?, fetch: Bool = true) async -> NSImage? {
        guard let host = host(of: url) else { return nil }
        if let image = memory.object(forKey: host as NSString) { return image }
        if let image = await read(host).flatMap(NSImage.init(data:)) {
            memory.setObject(image, forKey: host as NSString)
            return image
        }
        // An icon saved before sharper icons existed still shows at once, and a better one is
        // fetched in the background for next time: an icon never goes missing.
        if let legacy = await readLegacy(host).flatMap(NSImage.init(data:)) {
            memory.setObject(legacy, forKey: host as NSString)
            if fetch, inFlight.insert(host).inserted {
                Task { _ = await fetchFromSite(host); inFlight.remove(host) }
            }
            return legacy
        }
        guard fetch, inFlight.insert(host).inserted else { return nil }
        defer { inFlight.remove(host) }
        guard let png = await fetchFromSite(host), let image = NSImage(data: png) else { return nil }
        memory.setObject(image, forKey: host as NSString)
        return image
    }

    /// Reads the home page's <link rel=icon> (largest apple-touch-icon first), else /favicon.ico.
    @concurrent nonisolated private static func fetchFromSite(_ host: String) async -> Data? {
        guard let home = URL(string: "https://\(host)/") else { return nil }
        var candidates: [URL] = []
        if let (data, response) = try? await session.data(from: home) {
            let html = String(decoding: data.prefix(300_000), as: UTF8.self)
            let base = response.url ?? home
            let links = html.matches(of: /<link\b[^>]*>/.ignoresCase()).map { String($0.output) }
                .filter { $0.range(of: #"rel\s*=\s*["'][^"']*icon"#, options: [.regularExpression, .caseInsensitive]) != nil }
                .sorted { score($0) > score($1) }
            for link in links {
                if let match = link.firstMatch(of: /href\s*=\s*["']([^"']+)["']/.ignoresCase()),
                   let url = URL(string: String(match.output.1).replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL,
                   ["https", "data"].contains(url.scheme?.lowercased()) {
                    candidates.append(url)
                }
            }
        }
        candidates.append(home.appending(path: "favicon.ico"))
        for url in candidates {
            if let png = await fetch(url, host: host) { return png }
        }
        return nil
    }

    /// Same ranking as the page script, for raw <link> tags.
    nonisolated private static func score(_ link: String) -> Int {
        let lower = link.lowercased()
        if lower.contains("sizes=\"any\"") || lower.contains("svg") { return 2000 }
        if lower.contains("apple-touch") { return 20 }
        let size = lower.firstMatch(of: /sizes\s*=\s*["'](\d+)x/).flatMap { Int($0.output.1) }
        return size ?? 32
    }

    /// Runs after a page finishes loading; fetches each host's icon once per launch and applies it to every tab on that host.
    static func refresh(_ webView: WKWebView, in store: BrowserStore) async {
        guard let host = host(of: webView.url) else { return }
        var image = memory.object(forKey: host as NSString)
        if image == nil {
            guard inFlight.insert(host).inserted else { return }
            defer { inFlight.remove(host) }
            // Isolated world: the page can't tamper with the DOM APIs the script uses.
            let href = (try? await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)) as? String ?? ""
            guard let url = URL(string: href).flatMap({ secure($0, page: host) })
                    ?? URL(string: "/favicon.ico", relativeTo: webView.url).flatMap({ secure($0, page: host) }),
                  let png = await fetch(url, host: host), let fetched = NSImage(data: png) else { return }
            memory.setObject(fetched, forKey: host as NSString)
            image = fetched
        }
        for tab in store.spaces.flatMap(\.allTabs) where self.host(of: tab.url) == host {
            tab.favicon = image
        }
    }

    private static func host(of url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url.host()?.lowercased()
    }

    /// ATS only allows arbitrary loads inside web content, so plain-http icons are tried over https.
    /// A public page can't point the browser itself at a local or private-network address.
    private static func secure(_ url: URL, page: String) -> URL? {
        let url = url.absoluteURL
        if let host = url.host(), WebViewDelegate.isPrivateOrLocal(host: host),
           !WebViewDelegate.isPrivateOrLocal(host: page) { return nil }
        switch url.scheme?.lowercased() {
        case "https", "data":
            return url
        case "http":
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.scheme = "https"
            return components?.url
        default:
            return nil
        }
    }

    @concurrent nonisolated private static func fetch(_ url: URL, host: String) async -> Data? {
        guard let (data, response) = try? await session.data(from: url), data.count < 2_000_000,
              (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? true,
              let png = thumbnail(data) else { return nil }
        try? SecureStorage.write(png, to: file(for: host))
        return png
    }

    @concurrent nonisolated private static func read(_ host: String) async -> Data? {
        SecureStorage.read(file(for: host))
    }

    @concurrent nonisolated private static func readLegacy(_ host: String) async -> Data? {
        SecureStorage.read(file(for: host, version: ""))
    }

    /// v2 = 96 px icons picked Zen-style; unversioned names hold the older 32 px ones.
    nonisolated private static func file(for host: String, version: String = "v2|") -> URL {
        let name = SHA256.hash(data: Data((version + host).utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name)
    }

    // MARK: Icon colour

    private static let accents = NSCache<NSImage, NSColor>()

    /// The icon's main colour (Zen tints the selected Essential with it): the average of its
    /// coloured pixels, ignoring transparent, near-white, near-black and grey ones. Nil for
    /// monochrome icons.
    static func accent(of image: NSImage) -> NSColor? {
        if let cached = accents.object(forKey: image) { return cached == .clear ? nil : cached }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let color = pixels.withUnsafeMutableBytes { buffer -> NSColor? in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            var r = 0.0, g = 0.0, b = 0.0, weight = 0.0
            for i in stride(from: 0, to: side * side * 4, by: 4) {
                let a = Double(buffer[i + 3]) / 255
                guard a > 0.5 else { continue }
                let pr = Double(buffer[i]) / 255 / a, pg = Double(buffer[i + 1]) / 255 / a, pb = Double(buffer[i + 2]) / 255 / a
                let maxC = max(pr, pg, pb), minC = min(pr, pg, pb)
                let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
                guard saturation > 0.25, maxC > 0.2 else { continue }
                let w = saturation * a
                r += pr * w; g += pg * w; b += pb * w; weight += w
            }
            guard weight > 2 else { return nil }
            return NSColor(srgbRed: r / weight, green: g / weight, blue: b / weight, alpha: 1)
        }
        accents.setObject(color ?? .clear, forKey: image)
        return color
    }

    /// Decodes any format NSImage knows (ICO, PNG, SVG…) and redraws it aspect-fit into a small PNG.
    nonisolated private static func thumbnail(_ data: Data) -> Data? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let scale = CGFloat(side) / max(image.size.width, image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = NSRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                          width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
