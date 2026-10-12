#!/bin/bash
# Renders the Debug app with a throwaway session and writes a PNG of its window.
# Usage: ./scripts/snapshot.sh out.png [session.json] [delay-seconds]
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
session="$(mktemp -d)/session.json"
if [[ -n "${2:-}" ]]; then cp "$2" "$session"; fi
rm -f "$out"
# Launch through LaunchServices: exec'ing the binary directly never brings up the window.
/usr/bin/open -n -W --env BROWSER_SESSION="$session" --env BROWSER_SNAPSHOT="$out" \
    --env BROWSER_SNAPSHOT_DELAY="${3:-4}" build/DerivedData/Build/Products/Debug/Browser.app &
launcher=$!
( sleep $(( ${3:-4} + 20 )); kill $launcher 2>/dev/null ) &
wait $launcher || true
test -f "$out" && echo "$out"
