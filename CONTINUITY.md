# Personal WebKit Browser — Continuity

## Status
Planning only. Awaiting user approval before research/prototype/implementation.
No application code, Xcode project, builds, tests, or commits yet.
Workspace initially contains only inspiracao/ and .DS_Store; no .git directory observed.
All four PNGs in inspiracao/ were opened and visually inspected.
Shell PATH did not resolve ls or rg. Absolute /bin/ls and /usr/bin/find worked.

## User requirements
- Respond in Portuguese; write code and comments in English.
- Native personal browser for macOS 26, Swift + SwiftUI, Xcode project, WKWebView.
- Native Liquid Glass APIs, including glassEffect; simple local persistence.
- Show short plan and folder structure, then wait for explicit OK.
- Phase 0 before MVP: research public paths for macOS Passwords, verification codes and passkeys; build minimal prototype and report actual results.
- Investigate official iCloud Passwords extension through WKWebExtension, passkey entitlements, and other public AutoFill APIs.
- No private APIs without asking user first.
- Phase 1: vertical sidebar, pinned tabs, Spaces, switching shortcut or gesture, Cmd+T/Cmd+L command bar for URLs/search/open tabs, back/forward/reload/loading, focus shortcut, session persistence.
- Phase 2 only after stable MVP: split view, automatic old-tab archiving, mini external-link window, general extension support.
- Small commits per working step. Run xcodebuild after each code change; fix failures before proceeding.
- Prioritize smooth UI; measure memory rather than assume WebKit guarantees lower usage.
- Keep this continuity file updated for another agent.

## Visual inspection
- 18.57.02: wide left sidebar, native window buttons, two pinned icon tiles, Archive row, separator, Add Tab, vertical favicon/title rows. Selected row uses rounded translucent highlight. Bottom avatar, three-dot Space indicator, utility button. Content panel has rounded corners and top pill-shaped address field with circular controls.
- 19.00.48: site-settings popover anchored to address controls. Translucent blue/gray surface, thin bright edge, large corners, section separators, left icons/labels and right switches. Visible security, camera, microphone, sound, pop-out, data/cookies and permissions entries. These entries are visual references, not extra MVP scope.
- 19.01.08 and 19.02.17: near-identical new-tab composition. Sidebar carries navigation, pill address field, pinned tile, folder and tabs; bottom Space indicator. Large dark content surface with central search pill and smaller iCloud Tabs pill. A rounded video overlay covers lower-right area; its actual functionality cannot be inferred from a still image.
- Appearance: cool blue/green/violet translucency, softly lit borders, restrained shadows, generous space, rounded rectangles and capsules, sans-serif system-like typography. Exact font, dimensions and animations cannot be verified from screenshots.
- Proposed identity: neutral system materials, restrained Space accent, original app mark and platform symbols, glass concentrated on chrome, readable opaque web content. Suggested short sidebar/selection/popover transitions with accessibility preferences respected.

## Proposed plan (awaits approval)
1. Phase 0: inspect macOS/Xcode/SDK/signing availability; research official Apple/WebKit documentation; prototype WKWebView credential scenarios and extension loading. Separate build success, runtime success, actual credential completion, unsupported paths and unavailable tests. Report before MVP.
2. Phase 1: build window/navigation/sidebar/pins, then Spaces/command bar/focus, then atomic JSON session persistence. Restore tabs lazily to avoid loading all pages at startup. Confirm whether Spaces require isolated website data during design.
3. Validate session recovery, shortcuts, UI responsiveness and memory including WebKit subprocesses. Small commits with passing builds.
4. Phase 2 only after MVP stability.

## Proposed folders (not created)
Browser.xcodeproj/
Browser/App/
Browser/Models/
Browser/WebKit/
Browser/Views/
Browser/Persistence/
Browser/Resources/
PasswordProbe/
Tests/
docs/phase-0-passwords.md
inspiracao/
CONTINUITY.md

## Next step
Wait for user's OK. Then read relevant native Apple design skill before building UI, verify environment, research public APIs, and start Phase 0 only. No password integration has been researched or tested yet; do not claim support.

## User additions — pending initial plan approval
- Provide migration/import from the user's Zen browser into this browser. User asks to transfer everything; inventory data categories and verify actual export/import support before promising completeness. Assess bookmarks, history, open/pinned tabs, Spaces/workspaces, settings, passwords, cookies/sessions and extensions. Explain unsupported categories explicitly. Do not access the Zen profile or credentials merely to plan this feature.
- Sidebar width must be user-adjustable and persisted with the session/preferences.
- Address/search field must live inside the sidebar, matching reference 19.02.17. Cmd+T/Cmd+L must integrate with this field. Define keyboard focus behavior when the sidebar is hidden.
- Add migration assessment after Phase 0; implement supported import paths as part of Phase 1, preserving the Zen source data.
- These additions refine the plan; they do not constitute the initial OK to begin Phase 0.
