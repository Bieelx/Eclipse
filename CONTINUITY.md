# Personal WebKit Browser — Agent Handoff

Last updated: 2026-10-12, after the user requested a context handoff.

## Current state — read this first

Phase 0 has a working, buildable diagnostic app and recorded findings. **The browser MVP has not been implemented.**

The user explicitly chose: **“Avançar no MVP; manter Senhas pendente.”** Proceed with Phase 1 without asking for permission again. Keep Apple Passwords integration visibly documented as unresolved. Do not introduce private APIs without asking.

The last action before this handoff was checking the completed diagnostic run and saving this document. No PasswordProbe, fixture server, or check-probe process was found running at handoff.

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
- No subagents were used or authorized.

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

1. The user asked to stop and write handoff; this document fulfills that request. On resumption, continue from here.
2. Read current git status/log; handoff commits should preserve all source and docs changes.
3. Do not redo the planning/approval exchange. User explicitly approved proceeding with MVP while Senhas remains unresolved.
4. Optionally rerun Firefox package once with the corrected launcher and record the result; do not let this block MVP.
5. Add actual Browser target to existing Xcode project. Keep PasswordProbe separate.
6. Build first native window/sidebar/navigation slice; sidebar resizable, search/address inside it. Use native glass APIs for browser chrome.
7. Add tab model/pins, Spaces, command field, focus shortcuts, then safe JSON persistence and lazy restoration. Use separate website data stores per Space if implementing isolated login profiles; do not conflate visual tab grouping with proven data isolation.
8. Research Zen migration paths, preserve original profile, expose supported categories and limitations. No importer exists yet.
9. Run xcodebuild after each code change, leave one meaningful runnable check for nontrivial logic, commit each working slice.
10. Keep Phase 2 out until MVP is stable. Keep Passwords, macOS 26 runtime, UI/manual tests and memory measurements clearly marked pending.
