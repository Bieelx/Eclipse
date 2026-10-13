import AuthenticationServices
import Observation
import Security

/// WebKit owns the website's WebAuthn ceremony. This only manages browser consent.
@MainActor
@Observable
final class BrowserPasskeys {
    private(set) var authorization = ASAuthorizationWebBrowserPublicKeyCredentialManager.AuthorizationState.notDetermined
    private(set) var isRequesting = false
    let hasBrowserEntitlement: Bool
    @ObservationIgnored private let manager = ASAuthorizationWebBrowserPublicKeyCredentialManager()

    init() {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        if SecCodeCopySelf([], &code) == errSecSuccess, let code,
           SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
           SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
           let information = information as? [String: Any],
           let entitlements = information[kSecCodeInfoEntitlementsDict as String] as? [String: Any] {
            hasBrowserEntitlement = entitlements["com.apple.developer.web-browser.public-key-credential"] as? Bool == true
        } else {
            hasBrowserEntitlement = false
        }
        refresh()
    }

    var canRequestAccess: Bool {
        hasBrowserEntitlement && authorization == .notDetermined && !isRequesting
    }

    var status: String {
        guard hasBrowserEntitlement else { return "Unavailable in this build" }
        switch authorization {
        case .authorized: return "Access allowed"
        case .denied: return "Access denied"
        case .notDetermined: return "Permission needed"
        @unknown default: return "Unknown access state"
        }
    }

    var explanation: String {
        guard hasBrowserEntitlement else {
            return "This build is not configured for access to saved passkeys. An Apple-approved browser build is required."
        }
        switch authorization {
        case .authorized:
            return "Websites can ask macOS to use saved passkeys. Complete sign-in in the website’s passkey dialog."
        case .denied:
            return "To allow access, open System Settings → Privacy & Security → Passkeys Access for Web Browsers."
        case .notDetermined:
            return "Allow Browser to request saved passkeys when you sign in to websites."
        @unknown default:
            return "macOS returned an unrecognized permission state."
        }
    }

    func refresh() {
        authorization = manager.authorizationStateForPlatformCredentials
    }

    func requestAccess() {
        refresh()
        // Consent can report authorized even in an ad-hoc build without the capability.
        guard canRequestAccess else { return }
        isRequesting = true
        manager.requestAuthorizationForPublicKeyCredentials { [weak self] state in
            Task { @MainActor in
                self?.authorization = state
                self?.isRequesting = false
            }
        }
    }
}
