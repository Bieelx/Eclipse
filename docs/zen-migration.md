# Zen → Browser migration inventory

Status: Spaces, pins, Essentials and open tabs are importable via File > Import from Zen… (`Browser/Model/ZenImport.swift`, check: `scripts/check-zen.sh`). Other categories remain research only. Snapshot taken 2026-10-12 while Zen was **running**.

Method: read-only. SQLite files were opened with `?immutable=1&mode=ro` (one count was repeated on a temporary copy that included the WAL file, then the copy was deleted). The `mozLz4` files were decoded with a decoder written using only the Python standard library. This document records file names, schemas, key names and aggregate counts only. It contains no URLs, titles, hosts, cookie values or credentials. `logins.json`, `logins.db`, `key4.db` and `cert9.db` were **not opened**.

## Profile location

`~/Library/Application Support/zen/`

| Item | Notes |
|---|---|
| `installs.ini` | Its `Default=` entry selects the profile this install uses. This is the source of truth. |
| `profiles.ini` | 3 profiles. The one marked `Default=1` is **not** the profile in use. Do not rely on it. |
| `Profiles/zw1c2y0w.Default (release)` | **The profile in use.** About 2.3 GB, 80+ entries, written continuously. `.parentlock` was present. |
| `Profiles/esdpplak.Default (release)-1` | Legacy profile, last written 2026-05-29, 342 MB. It has its own `zen-sessions.jsonlz4`, `sessionstore.jsonlz4` and `logins.json`. Ignore it unless the user asks. |
| `Profiles/0a63xlfl.Default Profile` | Empty (4 KB). |
| `Profile Groups/89d555ef.sqlite` | Firefox profile-selector store. `Profiles` table has 0 rows. Not relevant. |

Relevant files in the profile in use (sizes approximate):

| File | Size | Content |
|---|---|---|
| `places.sqlite` (+ `-wal` 2.4 MB) | 10 MB | Bookmarks, history, keywords, Zen bookmark↔workspace table |
| `favicons.sqlite` (+ `-wal`) | 2.4 MB | Favicons (`moz_icons`, 384 rows) |
| `zen-sessions.jsonlz4` | 1.6 MB | **Zen's own store for Spaces, pinned/essential tabs and folders** |
| `zen-sessions-backup/` | 22 files | Hourly-ish rotating copies of the above, plus `clean.jsonlz4` |
| `sessionstore-backups/recovery.jsonlz4` | 8.5 MB | Firefox session (windows, tabs, closed tabs, session cookies) |
| `sessionstore-backups/previous.jsonlz4`, `upgrade.jsonlz4-*` | 6–8 MB each | Older session snapshots |
| `containers.json` | 630 B | Firefox Multi-Account Containers (contextual identities) |
| `cookies.sqlite` (+ `-wal` 720 KB) | 2 MB | Persistent cookies, **stored as unencrypted plaintext** |
| `logins.json`, `logins-backup.json`, `logins.db`, `key4.db` | 43 KB / 43 KB / 360 KB / 290 KB | Saved passwords (NSS-encrypted). Not opened. |
| `prefs.js` | 38 KB | 537 `user_pref` entries, 23 of them `zen.*` |
| `search.json.mozlz4` | 369 B | Search engine configuration |
| `content-prefs.sqlite` | 256 KB | Per-site zoom and similar |
| `permissions.sqlite` | 229 KB | Site permissions (536 rows) |
| `extensions.json`, `extensions/*.xpi` | 60 KB / 5 XPIs | Installed add-ons |
| `zen-keyboard-shortcuts.json` | 37 KB | 142 shortcut definitions |
| `zen-boosts.jsonlz4` | 4.7 KB | Per-site "Boosts" (5 sites) |
| `zen-themes.json`, `zen-live-folders.jsonlz4` | 2 B / 15 B | Both empty |
| `chrome/` (`userChrome.css`, `sine-mods/` 11 entries, `JS/` 9 entries) | — | Zen/Sine mods and userChrome customizations |
| `storage/`, `webappsstore.sqlite`, `storage.sqlite` | — | localStorage/IndexedDB/cache for each origin, in Gecko format |
| `signedInUser.json`, `weave/`, `synced-tabs.db` | — | Firefox Account / Sync state |
| `autofill-profiles.json`, `formhistory.sqlite` | 1.6 KB / 256 KB | Address autofill / form history (`moz_formhistory` has 0 rows) |

## Category summary

| Category | Source | Feasibility | Notes |
|---|---|---|---|
| Bookmarks | `places.sqlite` | **Importable** | Small: 4 bookmarks, 1 user folder |
| History | `places.sqlite` | **Importable** (needs our own history store) | About 2.3k places, 3.4k visits, about 48 days |
| Open tabs | `zen-sessions.jsonlz4` / `recovery.jsonlz4` | **Partially** | Current URL only; back/forward stacks cannot be restored |
| Pinned / essential tabs | `zen-sessions.jsonlz4` | **Importable** | 53 pinned, 13 of them Essentials |
| Spaces | `zen-sessions.jsonlz4` | **Importable** (name, order, colour→hue) | 2 Spaces. Icons and gradients only partly; folders one level deep |
| Containers | `containers.json` + space `containerTabId` | **Partially** | Map to separate Space data stores. Cannot carry the data stored in them. |
| Settings / search engine | `prefs.js`, `search.json.mozlz4`, `content-prefs.sqlite` | **Partially** (a few values) | Default engine = app default, no custom engines |
| Passwords | `logins.json` + `key4.db` | **Not feasible in-app** → Apple Passwords via CSV | See below |
| Cookies / logged-in sessions | `cookies.sqlite`, sessionstore `cookies` | **Partially, opt-in, not recommended by default** | localStorage/IndexedDB tokens do not transfer |
| Extensions | `extensions/*.xpi`, `extensions.json` | **Not feasible as a migration**. You can reinstall them one at a time later. | WKWebExtension is Phase 2, and compatibility differs per extension |
| Zen mods / userChrome / Boosts | `chrome/`, `zen-boosts.jsonlz4` | **Not feasible** | They target Gecko/XUL chrome |

## Per-category detail

### Bookmarks — Importable

- Source: `places.sqlite` → `moz_bookmarks` (`type` 1=bookmark, 2=folder, 3=separator; `fk` → `moz_places.id`; `parent`/`position` give the tree). Roots have fixed GUIDs (`root________`, `menu________`, `toolbar_____`, `unfiled_____`, `mobile______`, `tags________`). Keywords are in `moz_keywords` (0 rows).
- Counts: 4 bookmarks, 7 folders (6 roots + 1 user folder), 0 separators, 0 keywords.
- Zen-specific: `zen_bookmarks_workspaces(bookmark_guid, workspace_uuid, …)` scopes bookmarks to a Space. It has **0 rows**, so no bookmark is scoped to a Space.
- How: copy `places.sqlite` with its `-wal` to a temp dir (or open it with `immutable=1` and accept that recent writes are missing), then walk the tree recursively. Timestamps are PRTime (microseconds since the Unix epoch).
- Alternative that needs no code: Zen's Library → Export Bookmarks to HTML (Netscape format).
- Limitation: the app has no bookmarks model yet. Given the volume (4), importing bookmarks as pinned tabs or skipping them is reasonable.

### History — Importable (needs a history store)

- Source: `moz_places` (URL, title, `visit_count`, `last_visit_date`, `hidden`, `frecency`) + `moz_historyvisits` (`place_id`, `visit_date`, `visit_type`).
- Counts (WAL included): 2,284 places (1,161 visible with ≥1 visit), 3,404 visits. Visits span about 48 days.
- How: read-only SQL on a copy. Import visible places with `last_visit_date` and `visit_count` (use `frecency` for ranking). Skip `hidden=1` rows (redirect targets, sub-frames).
- Limitation: WKWebView keeps no global history the app can write into. This requires our own history store, which is not planned for the MVP. Its realistic use is suggestions in the command field.
- Favicons: `favicons.sqlite` (`moz_icons`, `moz_icons_to_pages`, `moz_pages_w_icons`). These are optional; we can fetch favicons again lazily instead.

### Open tabs — Partially

- Sources, in order of preference:
  1. `zen-sessions.jsonlz4`, Zen's own store. Top-level keys: `spaces`, `tabs`, `folders`, `groups`, `splitViewData`, `lastCollected`.
  2. `sessionstore-backups/recovery.jsonlz4` (or `sessionstore.jsonlz4`, which is written only on a clean shutdown). Top-level keys: `windows`, `_closedWindows`, `cookies`, `global`, `savedGroups`, `selectedWindow`, `session`, `version`, `maxSplitViewId`. Each window repeats Zen's data (`spaces`, `folders`, `groups`, `activeZenSpace`, `splitViews`, `splitViewData`, `workspaceID`).
- Counts: 1 window with 61 tabs (60 in `zen-sessions`), 12 recently closed tabs, 2 closed windows. 53 of the tabs are pinned, so only about 7 are ordinary open tabs. 5 tabs are `zenIsEmpty` placeholders.
- Tab record: `entries[]` (back/forward stack; each entry has `url`, `title`, `scroll`, `triggeringPrincipal_base64`, …), `index` (1-based, points to the current entry), `pinned`, `hidden`, `lastAccessed`, `userContextId`, `image` (favicon, usually a `data:` URI), `groupId`, `formdata`, `scroll`, `storage` (sessionStorage for each origin).
- Format: `mozLz40\0` magic (8 bytes) + uint32 LE decompressed size + one LZ4 **block** (not frame). Swift can decode it with Apple's `Compression` framework (`COMPRESSION_LZ4_RAW`), using the size from the header.
- Limitations:
  - **Only the current URL of each tab can be restored.** WKWebView has no public API to build a back/forward list. `interactionState` is opaque data that WebKit produces, so it cannot be built from Gecko entries. Form data, scroll position and sessionStorage are lost.
  - Zen rewrites these files every few seconds while it runs. Copy them first, or import with Zen closed.
  - Skip `about:`, `chrome:`, `moz-extension:`, `view-source:` and `zenIsEmpty` tabs.

### Pinned and Essential tabs — Importable

- How Zen marks them on each tab:
  - `pinned: true` → pinned in the sidebar.
  - `zenEssential: true` → an Essential (the icon grid at the top). Essentials are also `pinned: true`.
  - `zenWorkspace: <space uuid> | null` → owning Space. In this data **6 Essentials have `zenWorkspace = null`**, so they are global. The other 7 belong to one Space each.
  - `_zenPinnedInitialState: { entry: { url, title }, image }` → the pin's "home" URL, which Zen resets the pin to. The current `entries[index-1]` may have drifted from it.
  - Other flags: `zenStaticLabel` (renamed pin, 2 tabs), `zenPinnedIcon`, `zenHasStaticIcon`, `zenSyncId`, `zenDefaultUserContextId`, `zenIsGlance`, `zenLiveFolderItemId`, `_zenIsActiveTab`.
- Counts by Space: Space 1 has 4 Essentials, 36 pinned, 4 normal. Space 2 has 3 Essentials, 4 pinned, 3 normal. 6 Essentials are global.
- Folders: `folders[]` (5, all pinned, 3 nested; `id`, `name`, `parentId`, `workspaceId`, `collapsed`, `userIcon`, `prevSiblingInfo`, `emptyTabIds`). Each folder has a matching `groups[]` record with the same id. 36 tabs carry a `groupId`.
- How: put each pin's `_zenPinnedInitialState.entry.url` (falling back to the current entry) into `Space.pinnedTabs`, and each Essential into `Space.essentials`, keeping the order of `tabs[]`. Use `zenStaticLabel` as the title when it is present.
- Essentials are per Space in our model (the icon grid); global ones are copied into every imported Space.
- Folders: each top-level Zen folder becomes a `Space.folders` entry (name, `collapsed` → closed) in its `workspaceId` Space; pins whose `groupId` is a folder go into it in `tabs[]` order. Nested folders merge into their top-level folder (hierarchy below one level is dropped). On the real data: 2 folders with 6 and 25 tabs (36 grouped tabs minus 5 `zenIsEmpty`).

### Spaces (Workspaces) and containers — Importable / Partially

- `spaces[]` record: `uuid`, `name`, `icon` (emoji/string), `theme { type: "gradient", gradientColors[], opacity, texture }`, `containerTabId`, `hasCollapsedPinnedTabs`. There are 2 Spaces, and 1 is bound to a container (`containerTabId` ≠ 0).
- `prefs.js` keys: `zen.workspaces.active`, `zen.workspaces.continue-where-left-off`, `zen.workspaces.indicator-position`, `zen.workspaces.show-workspace-indicator`.
- The older Zen tables `zen_workspaces` and `zen_pins` in `places.sqlite` are **absent**. This Zen version keeps everything in `zen-sessions.jsonlz4`. An importer must not depend on the old tables.
- `containers.json` (version 6): 6 identities (4 public), with keys `userContextId`, `name`, `color`, `icon`, `public`, `accessKey`. Tabs show `userContextId` 0 (46 tabs) and 1 (14 tabs).
- How: map each Zen Space to a `Space` with the same name. `hue` comes from the first gradient colour (hex → HSB hue). Map `uuid` to a new UUID; do not reuse it, because our `Space.id` is the key of its `WKWebsiteDataStore(forIdentifier:)`.
- Containers map naturally onto our design: each Space already has its own persistent `WKWebsiteDataStore`. Only the **boundary** carries over (which tabs belong together). Logins and site data inside a container do not carry over; see Cookies.
- Lost: the Space emoji icon (unless we add an icon field), gradient texture/opacity, split views (none in use).

### Settings and search engine — Partially

- `search.json.mozlz4` (version 14): 7 engines, all built-in config engines. There are no user-added engines and no aliases. `metaData.appDefaultEngineId = "google"`, and no user override (`defaultEngineId`) exists. Result: our default should be Google. There is nothing else to import.
- `prefs.js`: 537 prefs. Most are Gecko internals, telemetry or Sync bookkeeping. Candidates worth mapping by hand:
  - `intl.accept_languages`, `intl.locale.requested` → WebKit uses the system languages. Note them only.
  - `zen.tab-unloader.enabled` / `zen.tab-unloader.timeout-minutes` → feed into our planned lazy unload.
  - `zen.view.compact.enable-at-startup` → sidebar-hidden-on-launch preference, if we add one.
  - `zen.workspaces.continue-where-left-off` → restore-session-on-launch default.
- `content-prefs.sqlite`: per-site zoom (12 sites), last download/upload dirs, geolocation timestamps. Zoom could map to `WKWebView.pageZoom` for each host if we add per-site zoom.
- `permissions.sqlite`: 536 rows. Most are `storageAccessAPI`/`3rdPartyStorage` grants (Gecko-specific). There are also a few camera (11), microphone (9), notifications (10), geolocation (4), popup (1), and 14 external-protocol-handler approvals. Our app decides these in `WKUIDelegate`. They could be imported once we have our own permissions store. Low value; skip for the MVP.
- `zen-keyboard-shortcuts.json` (142 entries; keys `id`, `key`, `keycode`, `modifiers`, `action`, `group`, `disabled`, …). Mostly defaults, and they target Zen actions. **Not importable.** At most we can align our defaults with Zen's familiar ones.
- Zen Mods (`chrome/sine-mods`, `chrome/JS`, `userChrome.css`), `zen-themes.json` (empty), and Boosts (`zen-boosts.jsonlz4`, per-site CSS/colour tweaks for 5 sites): **not feasible**. They target Gecko's chrome and content. Boosts could in theory become `WKUserScript`/`WKUserStyleSheet`, but there are only 5 sites. Recreate them by hand if they are wanted.

### Passwords — Not feasible in-app; route to Apple Passwords

- Files: `logins.json` (+ `logins-backup.json`, and `logins.db` from a newer Zen build), encrypted with NSS using `key4.db`. These files were not opened.
- Decrypting them requires NSS (or reimplementing its PBE/3DES/AES key handling) plus the user's primary password, if one is set. This is security-sensitive, outside the browser's scope, and against the project rule of never copying secrets into our persistence.
- **Recommended path:**
  1. In Zen, open `about:logins` → ⋯ → *Export Passwords…* to a CSV file (Zen asks for OS authentication).
  2. In the macOS **Passwords** app, use File → *Import Passwords* and choose that CSV.
  3. Securely delete the CSV.

  The browser itself stores no passwords. (Apple Passwords integration was later dropped: macOS reserves it for Apple-approved browsers.)
- Note: the Apple iCloud Passwords Firefox extension is installed in Zen, so part of the vault may already be in Apple Passwords. Duplicates are possible on import.
- TOTP: Firefox does not store TOTP seeds in `logins.json`. Nothing to migrate.

### Cookies and logged-in sessions — Partially, opt-in only

- `cookies.sqlite` → `moz_cookies(originAttributes, name, value, host, path, expiry, lastAccessed, creationTime, isSecure, isHttpOnly, sameSite, schemeMap, isPartitionedAttributeSet, …)`.
  - Counts: 1,567 cookies across 404 hosts (23 already expired). 592 have non-empty `originAttributes` (129 distinct values). 378 of those carry a `partitionKey` (Total Cookie Protection / CHIPS), and the rest carry a `userContextId` (container).
  - `expiry` is in **milliseconds** in this schema version.
- Session-only cookies are not in `cookies.sqlite`. They live in the sessionstore `cookies` array (1,604 entries in `recovery.jsonlz4`).
- **Values are plaintext.** Firefox does not encrypt its cookie DB. Anyone who can read the profile can replay these sessions.
- Technically possible: build an `HTTPCookie` for each row (`.domain`, `.path`, `.name`, `.value`, `.expires`, `.secure`, `.sameSitePolicy`), then call `WKHTTPCookieStore.setCookie(_:)` on the target Space's `websiteDataStore.httpCookieStore`. Route by `originAttributes.userContextId` → Space.
- Limitations:
  - `HttpOnly` has no documented `HTTPCookiePropertyKey`, so the flag may be lost or need an undocumented key. Treat it as a risk.
  - Partitioned cookies (`partitionKey`, 378) cannot be expressed. WebKit partitions with its own ITP rules. Skip them.
  - Many modern sites keep auth in **localStorage / IndexedDB / service workers** (`storage/`, Gecko format). That data **cannot** be moved into WebKit, so a site may still show you as logged out even with its cookies.
  - Server-side checks (device binding, IP/UA fingerprint, Google/Microsoft session protection) often invalidate copied sessions or flag them as suspicious.
- Recommendation: **default to not importing cookies; log in again.** If it is offered, make it an explicit opt-in for each Space. Read from a temp copy and delete that copy afterwards, never write values to our JSON or logs, and import only first-party, non-partitioned, unexpired cookies.

### Extensions — Not feasible as automatic migration

- `extensions.json`: 15 add-ons. 6 are built-in system add-ons and 4 are built-in themes (both irrelevant). 4 are user-installed extensions (3 MV3, 1 MV2), and 1 is a user-installed dictionary. All are in `extensions/*.xpi`. The set includes an ad blocker, Apple's iCloud Passwords (Firefox edition), a pt-BR dictionary, and two small utilities.
- Format: an XPI is a signed ZIP containing `manifest.json` with Gecko-specific keys (`browser_specific_settings.gecko`, MV3 `background.scripts` event pages, `browser.*` promise APIs).
- WKWebExtension (macOS 15.4+) loads unpacked Safari-style web extensions (MV2/MV3, `browser.*` namespace). Caveats:
  - Each extension needs its own testing. API coverage differs (Phase 0 found `webNavigation.onHistoryStateUpdated` undefined for the Chrome iCloud Passwords build). The Firefox iCloud Passwords build is **untested** (see `CONTINUITY.md`).
  - Blocking `webRequest` (which full uBlock Origin relies on) is not available. Use `declarativeNetRequest`-based blockers, or native `WKContentRuleList`.
  - `nativeMessaging` targets (for example Apple's password helper) are not connected automatically.
  - Extension data (`browser-extension-data/`, `storage/`, `storage-sync-v2.sqlite`, extension prefs) does not transfer. Use each extension's own export/backup (for example an ad blocker's settings backup).
  - Mozilla signatures are irrelevant to WebKit. Gecko-only manifest keys are ignored or rejected.
  - Dictionaries: Firefox Hunspell dictionaries are not used. macOS has a built-in pt-BR spell checker.
- Recommendation: no migration. In Phase 2 (WKWebExtension support), install chosen extensions one at a time from their Safari/Chrome/unpacked builds and test each.

## Minimal importer proposal (for the feasible categories)

Scope for the MVP importer: **Spaces + pinned/Essential tabs + open tabs**. Then, optionally, bookmarks → pinned tabs. History, cookies and settings come later.

1. **Locate:** read `installs.ini` and resolve `Default=` relative to `~/Library/Application Support/zen/`. If several candidates exist, let the user pick. Warn if `.parentlock` exists and Zen is running, and suggest quitting Zen.
2. **Snapshot:** copy `zen-sessions.jsonlz4` into a temp dir (fallbacks: `zen-sessions-backup/clean.jsonlz4`, then `sessionstore-backups/recovery.jsonlz4` → `windows[0]`). Never open the original for writing.
3. **Decode:** check the `mozLz40\0` magic, read the uint32 LE size, and decompress with `COMPRESSION_LZ4_RAW` (Apple `Compression`). Then `JSONSerialization`, or a lenient `Decodable` struct that keeps only: spaces `{uuid, name, theme.gradientColors[0], containerTabId}`, tabs `{zenWorkspace, pinned, zenEssential, zenStaticLabel, _zenPinnedInitialState.entry.url, entries[index-1].{url,title}, zenIsEmpty, lastAccessed}`, and folders `{id, name, parentId, workspaceId, collapsed}`.
4. **Map:**
   - Zen space → `Space(name:, hue: hue(fromHex:), pinnedTabs:, tabs:)` with a **fresh** `UUID`, which also gives it a fresh, empty `WKWebsiteDataStore`.
   - Tabs with `pinned && !zenEssential` → `pinnedTabs`, or the folder named by `groupId`, in `tabs[]` order.
   - Essentials → `essentials`. Copy the global (`zenWorkspace == null`) ones into each Space.
   - Unpinned → `tabs`.
   - `BrowserTab(url:, title:)` only. Keep the `webView` nil so restoration stays lazy.
   - Drop empty, `about:`, `chrome:` and `moz-extension:` tabs.
5. **Persist:** write through the app's normal JSON session store (`[Space]` → `{id, name, hue, essentials[{id,url,title}], pinned[...], tabs[...], selectedTabID}`). Do not write a separate import format. Never include cookies, passwords, form data or sessionStorage.
6. **Report:** show a summary sheet with counts imported or skipped by category, plus the manual steps for passwords (CSV → Apple Passwords) and for extensions. Imports add new Spaces; they never merge or replace existing ones, so running an import again is safe.
7. **Later additions:**
   - Bookmarks: a recursive `moz_bookmarks` walk on a copied `places.sqlite`.
   - History: `moz_places` with visits, after we have a history store.
   - Per-Space opt-in cookie import, with the caveats above.

Tests: a fixture `.jsonlz4` built from synthetic data (never the user's profile) to cover decoding, Essential/pinned splitting and Space mapping.
