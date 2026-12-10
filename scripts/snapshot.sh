#!/bin/bash
# Renders the Debug app with a throwaway session and writes a PNG of its window.
# Usage: ./scripts/snapshot.sh out.png [session.json] [delay-seconds]
# BROWSER_SETTINGS=window:appearance captures the standalone settings window via its real menu command.
# Optional env: BROWSER_HITTEST="x,y;x,y" logs which view gets a click (to out.png.txt);
# BROWSER_SWIPE=<dx> feeds a synthetic trackpad swipe (+ = fingers left), BROWSER_SWIPE_END=0 holds it.
# BROWSER_EVAL='<js>' evaluates JS in the visible page, result in out.png.eval.txt.
# BROWSER_MIDDLECLICK=1 middle-clicks the centre of the page (after BROWSER_EVAL).
# BROWSER_SPLIT=1, BROWSER_LIBRARY=<section>, BROWSER_READER=1, BROWSER_FIND=1, BROWSER_ZAP=1 drive those features.
# BROWSER_INSTALL_EXTENSION='<path or store link>;…' installs extensions first; their load state
# and WebKit errors go to out.png.extensions.txt.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
session="$(mktemp -d)/session.json"
if [[ -n "${2:-}" ]]; then cp "$2" "$session"; fi
rm -f "$out" "$out.extensions.txt"
# Launch through LaunchServices: exec'ing the binary directly never brings up the window.
/usr/bin/open -n -W --env BROWSER_SESSION="$session" --env BROWSER_SNAPSHOT="$out" \
    --env BROWSER_SNAPSHOT_DELAY="${3:-4}" --env BROWSER_HITTEST="${BROWSER_HITTEST:-}" \
    --env BROWSER_SWIPE="${BROWSER_SWIPE:-}" --env BROWSER_SWIPE_END="${BROWSER_SWIPE_END:-}" --env BROWSER_EVAL="${BROWSER_EVAL:-}" \
    --env BROWSER_PIP="${BROWSER_PIP:-}" --env BROWSER_LIBRARY="${BROWSER_LIBRARY:-}" --env BROWSER_SETTINGS="${BROWSER_SETTINGS:-}" --env BROWSER_APPEARANCE="${BROWSER_APPEARANCE:-}" \
    --env BROWSER_SPLIT="${BROWSER_SPLIT:-}" --env BROWSER_LIBRARY="${BROWSER_LIBRARY:-}" --env BROWSER_READER="${BROWSER_READER:-}" \
    --env BROWSER_LINK_PREVIEW="${BROWSER_LINK_PREVIEW:-}" \
    --env BROWSER_FIND="${BROWSER_FIND:-}" --env BROWSER_ZAP="${BROWSER_ZAP:-}" --env BROWSER_MIDDLECLICK="${BROWSER_MIDDLECLICK:-}" --env BROWSER_CYCLE_TABS="${BROWSER_CYCLE_TABS:-}" \
    --env BROWSER_INSTALL_EXTENSION="${BROWSER_INSTALL_EXTENSION:-}" --env BROWSER_EXTENSION_REPORT="$out.extensions.txt" build/DerivedData/Build/Products/Debug/Eclipse.app &
launcher=$!
( sleep $(( ${3:-4} + 20 )); kill $launcher 2>/dev/null ) &
wait $launcher || true
if ! test -f "$out"; then
    BROWSER_SESSION="$session" BROWSER_SNAPSHOT="$out" \
        BROWSER_SNAPSHOT_DELAY="${3:-4}" BROWSER_HITTEST="${BROWSER_HITTEST:-}" \
        BROWSER_SWIPE="${BROWSER_SWIPE:-}" BROWSER_SWIPE_END="${BROWSER_SWIPE_END:-}" \
        BROWSER_EVAL="${BROWSER_EVAL:-}" BROWSER_PIP="${BROWSER_PIP:-}" \
        build/DerivedData/Build/Products/Debug/Eclipse.app/Contents/MacOS/Eclipse || true
fi
test -f "$out" && echo "$out"
