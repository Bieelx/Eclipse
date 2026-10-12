import AppKit
import WebKit

/// Tab icons keyed by host: a memory cache backed by small PNGs, so restored tabs show icons without a web view.
enum Favicons {
    private static let memory = NSCache<NSString, NSImage>()
    private static var inFlight: Set<String> = []

    nonisolated private static let session = URLSession(configuration: .ephemeral)
    nonisolated private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appending(path: "Browser/favicons", directoryHint: .isDirectory)
    nonisolated private static let side = 32

    /// Picks the largest declared icon; always returns a string so the bridged result is never nil.
    private static let script = """
        (() => {
          const score = l => {
            const sizes = (l.getAttribute('sizes') || '').toLowerCase();
            if (sizes.includes('any')) return 1000;
            const n = Math.max(0, ...sizes.split(/\\s+/).map(s => parseInt(s) || 0));
            return n || (/apple/i.test(l.rel) ? 180 : 16);
          };
          const links = [...document.querySelectorAll(
            'link[rel~="icon"], link[rel~="apple-touch-icon"], link[rel~="apple-touch-icon-precomposed"]')]
            .filter(l => l.href);
          links.sort((a, b) => score(b) - score(a));
          return links.length ? links[0].href : '';
        })()
        """

    /// Memory or disk only: never touches the network or creates a web view.
    static func cached(for url: URL?) async -> NSImage? {
        guard let host = host(of: url) else { return nil }
        if let image = memory.object(forKey: host as NSString) { return image }
        return await read(host).flatMap(NSImage.init(data:))
    }

    /// Runs after a page finishes loading; fetches each host's icon once per launch and applies it to every tab on that host.
    static func refresh(_ webView: WKWebView, in store: BrowserStore) async {
        guard let host = host(of: webView.url) else { return }
        var image = memory.object(forKey: host as NSString)
        if image == nil {
            guard inFlight.insert(host).inserted else { return }
            defer { inFlight.remove(host) }
            let href = (try? await webView.evaluateJavaScript(script)) as? String ?? ""
            guard let url = URL(string: href).flatMap(secure) ?? URL(string: "/favicon.ico", relativeTo: webView.url).flatMap(secure),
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
    private static func secure(_ url: URL) -> URL? {
        let url = url.absoluteURL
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
        // Owner-only: file names list the hosts visited.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? png.write(to: file(for: host), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(for: host).path)
        return png
    }

    @concurrent nonisolated private static func read(_ host: String) async -> Data? {
        try? Data(contentsOf: file(for: host))
    }

    nonisolated private static func file(for host: String) -> URL {
        folder.appending(path: "\(host).png")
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
