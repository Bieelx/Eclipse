import AppKit

/// Optional photo per Space, kept as a small PNG next to the session (never inside session.json).
enum SpaceAvatars {
    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Browser/Avatars", directoryHint: .isDirectory)
    }

    static func url(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString).png") }

    static func load(_ id: UUID) -> NSImage? { NSImage(contentsOf: url(for: id)) }

    /// Center-crops to a square, downsizes to 128 px and stores it owner-only.
    static func save(from source: URL, for id: UUID) -> NSImage? {
        guard let image = NSImage(contentsOf: source),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = min(cg.width, cg.height)
        guard let square = cg.cropping(to: CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2,
                                                   width: side, height: side)) else { return nil }
        let px = 128
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: square, size: .zero).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try png.write(to: url(for: id), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(for: id).path)
        } catch {
            NSLog("%@", "Saving Space photo failed: \(error)")
            return nil
        }
        return NSImage(data: png)
    }

    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(for: id)) }
}
