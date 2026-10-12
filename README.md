# Personal WebKit Browser

Native macOS browser project using Swift, SwiftUI, and the system WebKit. Minimum deployment target: macOS 26.

Current milestone: **Phase 0 credential compatibility probe**. The browser MVP has not been built. Successful iCloud Passwords, verification-code, and passkey authentication have not been established.

Open `Browser.xcodeproj` in Xcode and select the `PasswordProbe` scheme, or build from the repository root:

```sh
./scripts/build-probe.sh
```

Run the baseline navigation/availability check with Python 3 (standard library only):

```sh
python3 scripts/check-probe.py
```

The check starts a loopback-only fixture server, launches the actual WKWebView app, and validates that navigation and WebAuthn availability queries finish. It does not treat API presence as successful authentication.

See [Phase 0 findings and reproduction steps](docs/phase-0-passwords.md), [recorded evidence](docs/evidence), and [continuity notes](CONTINUITY.md).

The approved MVP scope includes a resizable vertical sidebar with address/search inside it, pinned tabs, Spaces, a command field, focus mode, session restoration, and a Zen migration path whose supported data categories must be verified. General extension support and split view remain Phase 2.
