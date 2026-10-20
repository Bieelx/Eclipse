# Native ad and tracker protection

Open Library → Protection in the expanded sidebar (there is no shield in the normal sidebar). The expanded panel includes a global switch, per-site exceptions, EasyList, EasyPrivacy and uBlock Origin switches, cosmetic filtering, automatic/manual updates, custom blocked domains and the existing element picker. The site popover and Privacy settings link to this panel. English and Brazilian Portuguese are supported.

Protection starts enabled, preserving the previous tracking-blocker switch if it was off. Site exceptions include subdomains. Custom rules accept up to 500 domains; they are not an ABP/uBlock filter editor. Manual element removals remain separate page customizations. No setting automatically reloads a tab; the reload button is disabled during capture and floating PiP.

## Rules and privacy

- Bundled EasyList and EasyPrivacy snapshots work offline, including first launch. Their converted rules and provenance/license notices ship in Resources/blocking-*.
- Every initial navigation waits for compilation. Normal, private, popup and extension-created controllers register with one manager. It removes only its own lists.
- The manager uses WebKit's declarative request blocking and cosmetic filtering. It does not inject downloaded JavaScript or proxy traffic.
- Updates use an ephemeral, cookie-free URLSession. GitHub receives filter download requests, not page URLs/history. Automatic updates check every six hours and refresh lists at most daily; they can be disabled.
- Downloads use a version-pinned release after discovery, SHA-256 checksums, size/structure checks and WebKit compilation. All replacement lists must succeed before the on-disk snapshot and active rules change. A failed update keeps previous protection.
- Exceptions are appended to every list, because `ignore-previous-rules` does not cross list boundaries. Existing third-party extension rules are preserved.
- Counters show rules available, not blocked requests. No request log is collected.

## uBlock Origin lists and page fixes

The third list combines uBlock Origin's filters, privacy, badware, quick-fixes and unbreak lists with Peter Lowe's server list (about 19,500 rules), plus a few built-in request rules for Outlook.com and YouTube ad endpoints (`BlockingRules.builtin`).

`Resources/blocking-scriptlets.js` handles ads that request rules can't reach. It is bundled, runs in the page world at document start and exits at once on any other host. On YouTube it removes `adPlacements`/`adSlots`/`playerAds` from the player response (JSON.parse, `ytInitialPlayerResponse`, fetch and XHR for `/youtubei/v1/player|next|get_watch|reel`), hides ad slots, and as a fallback skips or mutes and plays stitched ads at 16×. On Outlook.com it hides the inbox and right-rail ad containers. It asks the app (`eclipseShield` handler) whether the uBlock list is on and the site is not allowed; the answer applies without reinstalling scripts.

## Limits

This is not the full uBlock Origin engine: generic scriptlets and procedural filters from the lists are skipped by the converter. YouTube changes its ad delivery often; when an ad slips through, update `blocking-scriptlets.js` (uAssets `filters.txt` shows the current countermeasures). See [the converter's compatibility documentation](https://github.com/bnema/ublock-webkit-filters#filter-conversion). Sources and bundled file hashes are in `Browser/Resources/blocking-SOURCES.txt`.

## Checks

Build with `scripts/build.sh`, then run `scripts/check-blocking.sh` (also runs the scriptlet's JavaScriptCore check; `BROWSER_BLOCKING_UPDATE_CHECK=1` downloads a live update, `BROWSER_BLOCKING_YOUTUBE_CHECK=1` loads a real YouTube video). It validates domain boundaries and malformed input, and runs real WKWebView requests against a loopback HTTP server. It tests bundled ad/tracker rules, cosmetic hiding, individual/global switches, multiple controllers, custom domains, exceptions and keeping working rules after a failed update. An unrelated rule list must survive disabling native protection. The fixture uses its own session, settings and rule cache.
