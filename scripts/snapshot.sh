#!/bin/bash
# Renders the Debug app with a throwaway session and writes a PNG of its window.
# Usage: ./scripts/snapshot.sh out.png [session.json] [delay-seconds]
# Optional env: BROWSER_HITTEST="x,y;x,y" logs which view gets a click (to out.png.txt);
# BROWSER_SWIPE=<dx> feeds a synthetic trackpad swipe (+ = fingers left), BROWSER_SWIPE_END=0 holds it.
# BROWSER_EVAL='<js>' evaluates JS in the visible page, result in out.png.eval.txt.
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
    --env BROWSER_INSTALL_EXTENSION="${BROWSER_INSTALL_EXTENSION:-}" --env BROWSER_EXTENSION_REPORT="$out.extensions.txt" build/DerivedData/Build/Products/Debug/Browser.app &
launcher=$!
( sleep $(( ${3:-4} + 20 )); kill $launcher 2>/dev/null ) &
wait $launcher || true
test -f "$out" && echo "$out"
