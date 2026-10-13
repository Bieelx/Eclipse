import AuthenticationServices

@main
struct CheckPasskeys {
    @MainActor
    static func main() {
        // Run without the managed entitlement. Consent alone must never enable the control.
        let passkeys = BrowserPasskeys()
        precondition(!passkeys.hasBrowserEntitlement)
        precondition(!passkeys.canRequestAccess)
        precondition(passkeys.status == "Unavailable in this build")
        passkeys.requestAccess()
        precondition(!passkeys.isRequesting, "An unconfigured build must not prompt for access")
        passkeys.refresh()
        precondition(!passkeys.canRequestAccess)
        print("Passkey capability guard passed; no credentials requested.")
    }
}
