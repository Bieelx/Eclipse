# Personal WebKit Browser — Agent Handoff

Last updated: 2026-10-12 (Claude Code session, MVP built).

## Current state — read this first

Last session (Claude Code, 2026-10-12) built the **Phase 1 MVP** in the `Browser` target. Apple Passwords stays **unresolved** (user: “Avançar no MVP; manter Senhas pendente”; later: “se travar na parte das senhas, siga em frente”). No private APIs.

The user asked for subagents: work was split across parallel subagents in git worktrees (`.claude/worktrees/`, gitignored), merged into `main` after build checks.

### Browser target (`Browser/`, synchronized folder — new files need no pbxproj edit)
- `BrowserApp.swift`: single `Window` scene, hidden title bar, menus/shortcuts (see README).
- `Model/BrowserStore.swift`: Spaces, selection, tabs, pins, Space delete (removes data store after release, with retry), recently-closed stack, idle unloading (30 min, skips media/capture), debounced JSON save via `withObservationTracking`, save on quit.
- `Model/BrowserTab.swift`: observable tab; WKWebView created lazily (`loadedWebView`) and `unload()`ed to free its process. KVO for title/url/loading/progress/back/forward.
- `Model/Space.swift`: per-Space `WKWebsiteDataStore(forIdentifier:)` (isolated cookies/logins).
- `Model/WebViewDelegate.swift`: popups → tabs, ⌘/middle-click → background tab, sheet-based JS dialogs/file picker (hidden tabs get defaults), downloads to ~/Downloads, crash handling.
- `Model/Session.swift` (pure structs + `SessionFile`), `Session+Live.swift` (bridges). Unreadable session is moved aside as `session.unreadable-<ts>.json`, never overwritten.
- `Model/AddressInput.swift`: text → URL or Google search. Check: `scripts/check-address.sh`.
- `Model/Favicons.swift`: favicon fetch after load, memory + `~/Library/Caches/Browser/favicons` cache; lazy tabs read cache only.
- `Model/ZenImport.swift`, `BrowserStore+ZenImport.swift`: File > Import from Zen… (Spaces/Essentials/pins/open tabs, append-only). Check: `scripts/check-zen.sh`. See `docs/zen-migration.md`.
- `Views/`: `BrowserWindow` (sidebar + rounded content panel, focus mode, floating command field, resize handle with persisted width), `Sidebar` (nav buttons, command field, pinned tiles, tab list, Space bar, trackpad swipe between Spaces, drag-to-pin), `CommandField` (address/search/open-tab switcher, glassEffect).

### Verified
- `./scripts/build.sh` BUILD SUCCEEDED; both check scripts pass.
- Launch smoke (seeded session.json): selected tab loaded lazily and its real title was persisted; unselected pinned tab created no web view. Corrupt session was set aside.
- **Not verified by hand** (no screen-recording/accessibility permission for agents): visual look, glass, drag & drop, swipe, focus behavior, dialogs. User must try these.

### Sidebar sections
Essentials (wide tiles, 1–4 per row) → pinned folders (collapsible) → pinned rows → divider → New Tab → regular tabs, in one List. Session keys `essentials`/`folders` are optional so older files load. Zen import keeps Essentials and folders (nested folders merged into top-level).

### Visual pass (after inspiracao/ references)
- `Views/Theme.swift`: measurements, Space gradient, `RowPlate` (selected/hover plate with hairline), `GlassCircleButton`.
- Frosted window + Space gradient; round glass buttons (sidebar toggle, back/forward/reload, Space menu, downloads); Space dots in glass capsule; address pill shows host + site-settings button (`SiteSettingsPopover`: secure badge, camera/mic per host, zoom per host, clear site data); `DownloadsPopover`.
- ⌘T opens a blank "New Tab" with centered glass search field. Sidebar address is plain text until clicked (avoids auto-focus stealing).
- Focus mode: mouse at left edge reveals floating sidebar.
- **UI review tool**: `./scripts/snapshot.sh out.png [session.json] [delay]` renders the Debug app with a throwaway session (`BROWSER_SESSION`, `BROWSER_SNAPSHOT`) and saves the window to PNG without screen-recording permission. Glass/materials do NOT render in it; layout and web content do. Fixture: `scripts/fixtures/ui-session.json`.

### Window chrome, swipe, login (2026-10-12, later)
- Empty unified `NSToolbar` (set in `TrafficLights`) gives native title-area metrics: traffic lights at (19,19). Only the top row aligns to them (`store.windowControls`); user asked to keep sidebar content at the old 8pt margins / 34pt rows. Content panel = `Theme.panelShape` (ConcentricRectangle with the window).
- Space swipe = `SpacePager` + `SpaceSwipe` (axis lock, finger-following with neighbours, distance+velocity settle, momentum swallowed). Testable with `BROWSER_SWIPE=<dx> ./scripts/snapshot.sh …` (+ = fingers left).
- Login: UA = Safari's (`applicationNameForUserAgent = "Version/<Safari major.minor> Safari/605.1.15"`). Teams/Google show normal sign-in pages in snapshots; real sign-in still needs a manual test. Popups only from user clicks (Safari-like); closing a popup reselects its opener. External app schemes ask via sheet. Quarantine on downloads, HTTPS upgrade, owner-only session/favicons, inspector Debug-only.

## User requirements and approved direction

- Speak Portuguese, tersely and clearly. Code and comments in English; documentation currently uses English.
- Personal macOS browser: Swift + SwiftUI, Xcode project, minimum macOS 26, system WKWebView.
- Use public native Liquid Glass APIs such as glassEffect in the actual browser interface. The Phase 0 diagnostic app is plain SwiftUI and does not represent the finished design.
- Native Apple polish, Arc-like organization, independent visual identity. No copied app marks or icons.
- Sidebar must be resizable; persist its width.
- Address/search field must be **inside the sidebar**, following reference 19.02.17. Cmd+T/Cmd+L integrate with that field. Define focus behavior when sidebar is hidden.
- MVP: vertical tabs, pinned tabs at top, Spaces, shortcut or gesture switching, URL/search/open-tab command field, back/forward/reload/loading, focus shortcut, session save/restore.
- User also wants migration of “everything” from Zen. Inventory categories and confirm feasibility before promising completeness: bookmarks, history, open/pinned tabs, Spaces, settings, passwords, cookies/sessions, extensions. Do not imply all can transfer. Zen profile has NOT been accessed.
- Phase 2 only after stable MVP: split view, automatic old-tab archival, mini external-link window, general WKWebExtension support.
- Small Git commits per functional step; run xcodebuild after code changes and fix compile errors before continuing.
- Prioritize UI responsiveness and low memory; measure WebKit subprocesses, not just app RSS. Lazy session restoration is planned; no memory-management implementation exists yet.
- Keep this handoff current before context exhaustion.

## Environment

Workspace: `/Users/bieelx/Dev/browser`.

- Host actually reports macOS **27.0.1**, build **26A434**, Apple Silicon. Do not call this a macOS 26 runtime test.
- Initially Command Line Tools only. User installed Xcode during this session.
- Active developer directory: `/Applications/Xcode.app/Contents/Developer`.
- Xcode **27.0**, build **27A266a**, bundled macOS SDK 27.0.
- Target deployment version is **26.0**. A genuine macOS 26 runtime remains untested.
- Existing CLT SDK: `/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`. Earlier swiftc compilation against that path succeeded. Trying to use this SDK with Xcode 27 failed lookup/deserialization; do not keep trying to force an unregistered SDK.
- Shell PATH is broken for normal commands: it was `/Users/bieelx/Users/bieelx/Programação/SDK/flutter`. Use absolute binaries or a per-command PATH. Do not rewrite user's global shell configuration.
- `rg` not found. Use `/usr/bin/grep`, `/usr/bin/find`, `/bin/ls` when needed.
- Python available at `/opt/homebrew/bin/python3` and `/usr/local/bin/python3`.
- Skill read: `/Users/bieelx/.agents/skills/apple-design/SKILL.md`. User was told this. Main applicable guidance: system typography, restrained materials, interruptible motion, reduced-motion/transparency support. It is a web-oriented skill; adapt principles to native APIs.
- Subagents authorized by the user on 2026-10-12.

## Repository and files

Git was initialized locally. No remote configured or publishing attempted.

Commits before handoff finalization:
- `c6ff9f1` — docs: record browser requirements and visual references
- `994f77b` — feat: add public API password compatibility probe

Check `git log` for the launcher fix and handoff commits created after this document was drafted.

Files:
- `Browser.xcodeproj/project.pbxproj`: manually created Xcode project, currently **only PasswordProbe target**.
- `Browser.xcodeproj/xcshareddata/xcschemes/PasswordProbe.xcscheme`: shared scheme.
- `PasswordProbe/PasswordProbeApp.swift`: SwiftUI diagnostic app, WKWebView, WKWebExtension loading/delegates, public AuthenticationServices checks.
- `PasswordProbe/Info.plist`: ad-hoc diagnostic app metadata, local networking enabled for fixture.
- `PasswordProbe/Fixtures/index.html`: localhost username/password/OTP form and manual disposable WebAuthn actions. CSP blocks form submission and external connections. No input values logged.
- `scripts/build-probe.sh`: normal xcodebuild, optional explicit `--clt` fallback. Normal build is authoritative now Xcode is installed.
- `scripts/check-probe.py`: standard-library Python loopback server + actual app smoke runner. Default app is `build/DerivedData/Build/Products/Debug/PasswordProbe.app`.
- `docs/phase-0-passwords.md`: detailed findings, limitations, citations, reproduction steps.
- `docs/evidence/`: diagnostic output and build logs. Not every test is a positive result; see below.
- `README.md`: current milestone and commands.
- `.gitignore`: ignores `.local/`, build artifacts, Xcode user data, .DS_Store.
- `inspiracao/`: four original PNGs, all viewed, committed.

## Latest build and test facts

Run from repository root:

```sh
./scripts/build-probe.sh
/opt/homebrew/bin/python3 scripts/check-probe.py
/opt/homebrew/bin/python3 scripts/check-probe.py --credential-requests
/opt/homebrew/bin/python3 scripts/check-probe.py --webauthn-request
/opt/homebrew/bin/python3 scripts/check-probe.py --extension .local/icloud-passwords
```

- **Latest xcodebuild: BUILD SUCCEEDED.** `docs/evidence/xcodebuild.txt` contains output. Nonfatal traditional-headermap warning remains; can set ALWAYS_SEARCH_USER_PATHS=NO during a future relevant project edit.
- Project and Info.plist previously passed `plutil -lint`.
- Baseline actual WKWebView navigation and availability-query smoke test passed.
- An explicit native app-password request returned `com.apple.AuthenticationServices.AuthorizationError` **1004** (failed). No credential was returned; do not claim the code alone identifies the cause.
- Public browser passkey authorization initially was `notDetermined` (2), returned `authorized` (0), and was 0 on a subsequent run of that build. A later re-signed/launched build again reported 2. Do not assume authorization persists across build/signing changes.
- Availability result on localhost: secureContext=true, PublicKeyCredential present, platformAuthenticator=false, conditionalMediation=false. False availability is not proof of an entitlement-specific failure.
- **Latest request-level WebAuthn check completed** after launcher fix: `NotAllowedError: The document is not focused.` This does not test an actual focused-user authentication flow and is NOT evidence of an entitlement denial.
- No completed password AutoFill, TOTP AutoFill, passkey registration or authenticated server login has been demonstrated. Manual focused tests and macOS 26 validation remain pending.

### Smoke launcher bug and fix

Directly executing the app binary from Python worked in some earlier runs, then left the process in the AppKit event loop without creating a window. No PROBE log lines appeared and the 30-second watchdog timed out. Process sampling showed an idle main run loop, not proof of an extension deadlock.

Changes made and built successfully:
- Give WindowGroup stable ID `password-probe`.
- Set `.defaultLaunchBehavior(.presented)` and `.restorationBehavior(.disabled)` for this diagnostic scene.
- Launch checks through `/usr/bin/open -n -W --stdout <temp> --stderr <temp> <app> --args --smoke …` instead of executing the Mach-O directly.
- Read the app's diagnostic output from the temporary stdout file.

The **latest LaunchServices-based run succeeded** and produced the focused-document WebAuthn error above. Logs now report **Launcher exit**, not app exit: `open` does not propagate the application's exit status. The runner also asserts the structured navigation/availability summary. It does not equate a passing harness with functioning credentials.

The request test still lacks guaranteed focus; do not spend time presenting its NotAllowedError as a Passwords platform restriction. Interactive focus/Touch ID testing can be done later.

## Extension findings

### Chrome edition — genuinely tested

Official Apple Chrome Web Store extension:
- ID `pejdijmoenmkgeppbflobdenhhabjlaj`
- Version **3.4.0**, manifest v3 service worker.
- Download: `https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0.0.0&acceptformat=crx3&x=id%3Dpejdijmoenmkgeppbflobdenhhabjlaj%26installsource%3Dondemand%26uc`
- CRX at `.local/icloud-passwords.crx`; extracted unmodified files at `.local/icloud-passwords/`.
- SHA-256 `610ddd342cab1f66c317da9a24206839829a7ba10376afbb21c94781c3d84f26`.

Actual outcomes:
- WKWebExtension parsed the extension.
- WKWebExtensionController loaded the context.
- Background failed at `chrome.webNavigation.onHistoryStateUpdated.addListener` because that event property was undefined in the tested runtime.
- No native-messaging delegate call occurred.
- Preserved evidence: **`docs/evidence/extension-chrome.txt`**. Prefer this over extension-smoke.txt, which was overwritten by a later Firefox startup timeout.

Static extension-code inspection shows `nativeMessaging` and `connectNative("com.apple.passwordmanager")`. WebKit's public native-messaging delegate can receive connection requests, but loading unpacked resources does not automatically connect to Apple's helper. No documented Apple helper adapter was implemented. The probe intentionally returns its own error if a native connection is reached; that is not an Apple rejection.

No vendor code was patched, no private APIs called, no system helper launched, no browser identity spoofed. Downloaded vendor resources are ignored by Git.

### Firefox edition — downloaded, NOT successfully tested

Official Apple-published Mozilla addon:
- Metadata: `https://addons.mozilla.org/api/v5/addons/addon/icloud-passwords/`
- Download: `https://addons.mozilla.org/firefox/downloads/file/4747750/icloud_passwords-3.3.0.xpi`
- Version **3.3.0**, manifest v3, background script rather than service worker.
- SHA-256 verified against Mozilla metadata: `9f89fbfb0b052453437c6eec8940c62314a9fc24fd31bffcbcfcfb66c106e933`.
- Files: `.local/icloud-passwords-firefox.xpi`, `.local/icloud-passwords-firefox/`.
- Attempted runtime check hit the direct-launch/no-window issue before logging anything. **No compatibility conclusion can be drawn.** Can rerun with fixed launcher if useful, but user has authorized MVP with Passwords pending.

## Public API research conclusions

Full sources and nuance are in `docs/phase-0-passwords.md`.

- Public WKWebExtension APIs exist on macOS 15.4+, including browser-side native-messaging delegates.
- WKWebView supports WebAuthn; API availability is separate from authorized, successful passkey use.
- Associated-domain route: `com.apple.developer.associated-domains` with webcredentials + website association is for an app's associated services, not arbitrary websites.
- `com.apple.developer.web-browser.public-key-credential`: Apple's documented managed capability for arbitrary relying-party browser requests. Documentation says an organization's Account Holder must request it and Apple reviews it. Ad-hoc insertion is not approval.
- `ASAuthorizationController.performAutoFillAssistedRequests()` is explicitly **unavailable on macOS** in the SDK header; iOS examples cannot be applied unchanged.
- AppKit NSTextContentType username/password/oneTimeCode and HTML autocomplete are public semantic hints. Their existence is not evidence of full Apple Passwords support in arbitrary WKWebView tabs.
- Credential-provider extensions supply a manager's own credentials; they are not an API for reading Apple's entire vault or TOTP seeds.
- ASWebAuthenticationSession uses a compatible default browser or Safari on macOS, not the current arbitrary WKWebView tab.
- No public general-purpose vault/TOTP-seed reader was identified. Do not copy secrets into JSON persistence.
- Apple page titled “Password use in web browsers” currently discusses WebAuthn/public-key types; do not infer generic password AutoFill from its title.

## Visual reference review (already completed — do not repeat unnecessarily)

All four PNGs were opened before any code.
- 18.57.02: wide left sidebar, traffic lights, two pinned icon tiles, folder/archive row, separator, Add Tab, vertical favicon/title rows. Rounded translucent selected row. Avatar, three-dot Space indicator and utility button at bottom. Rounded content panel and pill address field.
- 19.00.48: anchored site-settings popover, blue/gray glass, fine bright outline, large radii, grouped rows, icons/labels left and switches right. These controls are references, not added MVP requirements.
- 19.01.08 and 19.02.17: near-identical new-tab views; navigation and pill address field inside sidebar, pinned tile, folder/tabs, bottom Space dots. Dark content with centered search pill. Rounded video overlay lower-right; behavior cannot be established from a still image.
- Colors: blue/green/violet translucency, quiet shadows, ample spacing, system-like sans serif. Exact font/measurements and animation cannot be inferred.
- Proposed independent identity: neutral native materials, restrained accent per Space, system font and symbols, original app mark, opaque legible web content. Short interruptible transitions respecting reduced motion/transparency.

## Next actions

1. User manual pass on the UI (glass appearance, light mode, hover/drag/swipe, popovers, peek sidebar); fix what they report (drag/drop paths flagged as risky: `.itemProvider` on rows vs `List.onMove`).
2. Remaining MVP gaps: find in page (⌘F), history store (needed for Zen history import), per-site zoom persistence, download progress UI.
3. Passwords: still pending. Options recorded in `docs/phase-0-passwords.md`. Optionally rerun Firefox iCloud extension with fixed launcher.
4. Memory measurement with WebKit subprocesses (Activity Monitor/`footprint`), compare to Zen.
5. Phase 2 only after MVP is stable: split view, auto-archive (lastActive exists), mini window for external links (needs http/https URL handler registration), WKWebExtension support.
