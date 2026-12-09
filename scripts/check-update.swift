import CryptoKit
import Foundation

// Verify the actual download against the public key embedded in the distributed app.
// Usage: xcrun swift scripts/check-update.swift Eclipse.app appcast.xml Eclipse-version.dmg
let app = URL(filePath: CommandLine.arguments[1])
let feed = URL(filePath: CommandLine.arguments[2])
let archiveURL = URL(filePath: CommandLine.arguments[3])
let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appending(path: "Contents/Info.plist")), format: nil) as! [String: Any]
let xml = try XMLDocument(contentsOf: feed)
let enclosure = try xml.nodes(forXPath: "//enclosure").first as! XMLElement
let signature = Data(base64Encoded: enclosure.attribute(forName: "sparkle:edSignature")!.stringValue!)!
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: info["SUPublicEDKey"] as! String)!)
let archive = try Data(contentsOf: archiveURL)
precondition(Int(enclosure.attribute(forName: "length")!.stringValue!) == archive.count, "Archive length differs from appcast")
precondition(key.isValidSignature(signature, for: archive), "Archive signature does not match embedded public key")
var tampered = archive
tampered[tampered.count - 1] ^= 1
precondition(!key.isValidSignature(signature, for: tampered), "Tampered archive accepted")
let build = try xml.nodes(forXPath: "//*[local-name()='version']").first!.stringValue!
let version = try xml.nodes(forXPath: "//*[local-name()='shortVersionString']").first!.stringValue!
precondition(build == info["CFBundleVersion"] as? String && version == info["CFBundleShortVersionString"] as? String)
let expectedURL = "https://github.com/Bieelx/Eclipse/releases/download/v\(version)/\(archiveURL.lastPathComponent)"
precondition(enclosure.attribute(forName: "url")!.stringValue == expectedURL)
print("PASS: embedded update key, archive signature, tamper rejection, feed version and download URL")
