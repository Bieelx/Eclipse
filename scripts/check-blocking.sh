#!/bin/bash
# Build first. Local HTTP fixture and an isolated session; never touches the user's protection settings.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
server=""
launcher=""
trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null || true; [[ -z "$server" ]] || wait "$server" 2>/dev/null || true; [[ -z "$launcher" ]] || kill "$launcher" 2>/dev/null || true; rm -rf "$check_dir"' EXIT
xcrun swiftc -parse-as-library Browser/Model/BlockingRules.swift scripts/check-blocking.swift -o "$check_dir/check-rules"
"$check_dir/check-rules"
xcrun swiftc -parse-as-library scripts/check-scriptlets.swift -o "$check_dir/check-scriptlets"
"$check_dir/check-scriptlets"
python3 scripts/fixtures/blocking-server.py "$check_dir/port" &
server=$!
for ((i=0; i<30; i++)); do [[ -s "$check_dir/port" ]] && break; sleep 0.1; done
port="$(cat "$check_dir/port")"
open -n -W --env BROWSER_SESSION="$check_dir/session.json" \
    --env BROWSER_BLOCKING_UPDATE_CHECK="${BROWSER_BLOCKING_UPDATE_CHECK:-}" \
    --env BROWSER_BLOCKING_YOUTUBE_CHECK="${BROWSER_BLOCKING_YOUTUBE_CHECK:-}" \
    --env BROWSER_BLOCKING_CHECK="$check_dir/result.txt" --env BROWSER_BLOCKING_PORT="$port" \
    build/DerivedData/Build/Products/Debug/Eclipse.app &
launcher=$!
for ((i=0; i<180; i++)); do
    if [[ -f "$check_dir/result.txt" ]]; then
        cat "$check_dir/result.txt"
        grep -q '^PASS:' "$check_dir/result.txt"
        exit $?
    fi
    sleep 1
done
echo "Blocking check timed out" >&2
exit 1
