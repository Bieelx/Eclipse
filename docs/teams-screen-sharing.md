# Teams incoming screen sharing investigation

Status: unresolved. No production workaround applied.

## Observed on 2026-10-16

- An incoming shared screen displayed Teams' instruction to leave and rejoin. Rejoining did not recover it, according to the report.
- During inspection, sharing had stopped. A remote camera was rendering at 960×540, with `readyState === 4`, `paused === false`, and a live, unmuted video track.
- The installed Eclipse advertised Safari 27.0 on macOS 27.0.1 (26A434).
- Receiver capabilities included H.264, H.265, VP8 and VP9 profiles 0 and 2. Missing video codec APIs are not established as the cause.
- Console errors did not identify the failed shared-screen receiver. Source-map errors are not evidence of media failure.
- System logs contained Metal compiler `XPC_ERROR_CONNECTION_INVALID` failures in WebKit.GPU at 09:12:06. The same process later decoded camera video. These errors are a lead, not a confirmed cause of the sharing failure.
- Source review: autoplay defaults to allowed; camera and microphone permissions use the shared WebKit delegate. Background retention depends on capture or media playback. No Teams-specific codec overrides exist.

## Next reproduction

While the shared screen is failing, open Develop → JavaScript Console. Read media state without reloading or leaving the call:

```javascript
JSON.stringify([...document.querySelectorAll('video')].map(v => ({
  width: v.videoWidth,
  height: v.videoHeight,
  paused: v.paused,
  readyState: v.readyState,
  error: v.error?.message,
  tracks: v.srcObject?.getTracks().map(t => ({
    kind: t.kind,
    readyState: t.readyState,
    muted: t.muted
  }))
})))
```

Record whether audio and cameras still work, whether another attendee sees the same shared screen, and whether switching tabs preceded the failure. Correlate the failure time with WebKit media logs. If no video element exists, investigate Teams' subscription/signaling error before changing playback configuration. A live track with no decoded frames calls for receiver statistics and decoder investigation.

Do not clear website data, rewrite SDP, disable codecs, or change global GPU preferences without a reproduction supporting that change. Validate any eventual fix with a new share, a stopped/restarted share, and leaving/rejoining the meeting.

## Browser UI and call lifecycle updates (2026-10-16)

- Teams and Meet PiP now move the live page into a resizable floating window, preserving the participant grid and call controls. They do not use the video-only CSS fallback.
- Background call views retain their viewport while the foreground page resizes. Settings expand over the page without resizing it.
- Idle unloading excludes floating pages, the split page, and capture sessions. The Open Pages controls also protect calls and playing media.
- The isolated `scripts/check-motion.sh` check covers live process RAM, unchanged settings viewport, meeting-window ownership, controls, return, and meeting-host boundaries. It does not connect to a real meeting.
- Incoming screen sharing remains unverified; these changes do not establish a fix for the receiver issue above.

## Capture tool (2026-11-16)

Develop → Copy Call Diagnostics (enabled on meeting sites) copies the video elements, their tracks, decoded frame counts, page visibility and the tab's attachment state. Use it while the shared screen is missing, before leaving the call. A live track with `frames` not advancing points at decoding; no element for the share points at Teams' subscription.

## Observed on 2026-11-24

- Same meeting, same share: Safari showed it; Eclipse showed "leave and rejoin". The failure is specific to Eclipse, not WebKit or Teams alone.
- One `RTCPeerConnection` reached `connected` with 1 audio and 11 video transceivers (mids 0–11). Teams logged repeated `{"isTrusted":true}` / `{"isTrusted":false}` errors at `teams.cloud.microsoft:33`; a window `unhandledrejection` listener added from the console never saw them.
- GPU process logs had no video decode or VideoToolbox errors.
- No extensions installed and no site look/see-through active for Teams. The blocker was on for Teams (network rules, cosmetic hiding, scriptlets). Network rules only hit Microsoft telemetry (`browser.events.data.microsoft.com`) and third-party pings. The page-world shims (Notifications, Passkeys) also differ from Safari.
- Next: turn off protection for the Teams host and retest, then narrow it down.
