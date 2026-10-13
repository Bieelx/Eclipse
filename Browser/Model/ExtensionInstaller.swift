import CryptoKit
import Foundation

/// Turns a folder, .zip, .xpi or .crx into an unpacked extension folder.
nonisolated enum ExtensionArchive {
    /// Returns the folder inside `destination` that holds manifest.json.
    @concurrent static func unpack(_ source: URL, into destination: URL) async throws -> URL {
        let fm = FileManager.default
        if (try? source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            try fm.copyItem(at: source, to: destination)
        } else {
            var data = try Data(contentsOf: source)
            // A CRX is a signed header followed by a plain zip; whatever the file is called.
            if data.starts(with: Data("Cr24".utf8)) { data = try zip(fromCRX: data) }
            let zip = destination.deletingLastPathComponent().appending(path: "package.zip")
            try data.write(to: zip)
            try extract(zip, to: destination)
        }
        if fm.fileExists(atPath: destination.appending(path: "manifest.json").path) { return destination }
        // Release zips often wrap everything in one top-level folder.
        let children = try fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
            .filter { fm.fileExists(atPath: $0.appending(path: "manifest.json").path) }
        guard children.count == 1 else { throw ExtensionError("No manifest.json found in \(source.lastPathComponent).") }
        return children[0]
    }

    /// CRX3: "Cr24", version 3, header size, header. CRX2: "Cr24", version 2, key size, signature size, key, signature.
    static func zip(fromCRX data: Data) throws -> Data {
        func word(_ offset: Int) -> Int {
            data.dropFirst(offset).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        guard data.count > 16 else { throw ExtensionError("The CRX file is truncated.") }
        let start: Int
        switch word(4) {
        case 3: start = 12 + word(8)
        case 2: start = 16 + word(8) + word(12)
        default: throw ExtensionError("Unsupported CRX version \(word(4)).")
        }
        guard start < data.count else { throw ExtensionError("The CRX file is truncated.") }
        return Data(data.dropFirst(start))
    }

    /// Refuses symlinks and paths escaping the folder before letting unzip write anything.
    private static func extract(_ zip: URL, to destination: URL) throws {
        let listing = try run("/usr/bin/zipinfo", [zip.path])
        if listing.split(separator: "\n").contains(where: { $0.hasPrefix("l") }) {
            throw ExtensionError("The archive contains symbolic links.")
        }
        let names = try run("/usr/bin/zipinfo", ["-1", zip.path]).split(separator: "\n")
        if names.contains(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) {
            throw ExtensionError("The archive contains paths outside its folder.")
        }
        _ = try run("/usr/bin/unzip", ["-q", "-o", zip.path, "-d", destination.path])
    }

    private static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // unzip exits 1 for warnings (files still extracted); anything higher is a failure.
        guard process.terminationStatus <= 1 else {
            throw ExtensionError("\(URL(filePath: tool).lastPathComponent) failed (\(process.terminationStatus)); the archive may be damaged.")
        }
        return String(decoding: output, as: UTF8.self)
    }
}

/// Downloads from the Chrome Web Store and addons.mozilla.org.
nonisolated enum ExtensionStore {
    enum Reference: Equatable {
        case chrome(id: String)
        case firefox(slug: String)

        /// Store links, a bare 32-letter Chrome ID, or an AMO slug / add-on ID.
        init?(_ input: String) {
            let isChromeID = { (s: Substring) in s.wholeMatch(of: /[a-p]{32}/) != nil }
            if let url = URL(string: input), let host = url.host()?.lowercased() {
                let parts = url.pathComponents.map { Substring($0) }
                if host.hasSuffix("chromewebstore.google.com") || host == "chrome.google.com" {
                    guard let id = parts.last(where: isChromeID) else { return nil }
                    self = .chrome(id: String(id))
                } else if host == "addons.mozilla.org" {
                    guard let i = parts.firstIndex(of: "addon"), parts.indices.contains(i + 1) else { return nil }
                    self = .firefox(slug: String(parts[i + 1]))
                } else {
                    return nil
                }
            } else if isChromeID(Substring(input)) {
                self = .chrome(id: input)
            } else if input.wholeMatch(of: /[A-Za-z0-9._@{}\-]+/) != nil {
                self = .firefox(slug: input)
            } else {
                return nil
            }
        }
    }

    /// Saves the package into `folder`; returns it with the store's ID for the extension.
    @concurrent static func download(_ reference: Reference, into folder: URL) async throws
        -> (file: URL, id: String, source: ExtensionSource) {
        switch reference {
        case .chrome(let id):
            let url = URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0.0.0"
                          + "&acceptformat=crx3&x=id%3D\(id)%26installsource%3Dondemand%26uc")!
            let file = folder.appending(path: "\(id).crx")
            try await fetch(url).write(to: file)
            return (file, id, .chromeWebStore)
        case .firefox(let slug):
            let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
            let api = URL(string: "https://addons.mozilla.org/api/v5/addons/addon/\(encoded)/")!
            let addon = try JSONDecoder().decode(AMOAddon.self, from: await fetch(api))
            guard let file = addon.current_version?.file, let url = URL(string: file.url), url.scheme == "https" else {
                throw ExtensionError("addons.mozilla.org lists no downloadable version of “\(slug)”.")
            }
            let data = try await fetch(url)
            if let hash = file.hash, hash.hasPrefix("sha256:") {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest == hash.dropFirst("sha256:".count).lowercased() else {
                    throw ExtensionError("The downloaded add-on doesn’t match the SHA-256 published by Mozilla.")
                }
            }
            let target = folder.appending(path: "addon.xpi")
            try data.write(to: target)
            return (target, ExtensionManager.sanitize(addon.guid ?? slug), .firefoxAddons)
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ExtensionError(status == 404 ? "Extension not found in the store." : "Download failed (HTTP \(status)).")
        }
        return data
    }

    private struct AMOAddon: Decodable {
        var guid: String?
        var current_version: Version?
        struct Version: Decodable { var file: File? }
        struct File: Decodable { var url: String; var hash: String? }
    }
}
