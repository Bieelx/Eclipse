import Foundation

nonisolated struct Credential: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var host: String
    var username: String
    var password: String
    /// otpauth:// URL for two-factor codes (Apple Passwords and most managers export it).
    var otp: String?
    var created = Date()
}
