# Personal WebKit Browser

Native macOS browser project using Swift, SwiftUI, and the system WebKit. Minimum deployment target: macOS 26.

Current milestone: **Phase 1 MVP** (`Browser` scheme). Apple Passwords integration is still unresolved: successful iCloud Passwords, verification-code, and passkey authentication have not been established (see Phase 0 below).

```sh
./scripts/build.sh            # builds build/DerivedData/Build/Products/Debug/Browser.app
./scripts/check-address.sh    # runnable check for URL/search parsing
./scripts/check-zen.sh        # Zen importer check (synthetic fixture)
./scripts/snapshot.sh out.png scripts/fixtures/ui-session.json   # PNG of the window, throwaway session
```

Shortcuts: ⌘T new tab, ⌘L address, ⌘W close, ⇧⌘T reopen, ⌘D pin, ⌘S focus mode (hide sidebar), ⌘1–9 tabs, ⌃1–9 / ⌥⌘←→ Spaces, ⌃⌘N new Space, ⌘[ ⌘] ⌘R navigation.

Session is stored at `~/Library/Application Support/Browser/session.json` (URLs, titles and layout only). Each Space has its own persistent website data store.

## Phase 0: credential probe

Select the `PasswordProbe` scheme, or:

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
