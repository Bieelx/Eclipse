#!/bin/bash
# Build first. Plays a local clip in a throwaway session; never touches the user's tabs.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
port=$((20000 + RANDOM % 20000))
python3 scripts/fixtures/media-server.py "$port" &
server=$!
trap 'kill "$server" 2>/dev/null || true; rm -rf "$check_dir"' EXIT
for ((i=0; i<50; i++)); do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.1; done
open -n -W --env BROWSER_SESSION="$check_dir/session.json" \
    --env BROWSER_MEDIA_CHECK="$check_dir/result.txt" --env BROWSER_MEDIA_PORT="$port" \
    --env BROWSER_MEDIA_HOST="${BROWSER_MEDIA_HOST:-127.0.0.1}" --env BROWSER_MEDIA_URL="${BROWSER_MEDIA_URL:-}" \
    build/DerivedData/Build/Products/Debug/Eclipse.app &
launcher=$!
for ((i=0; i<120; i++)); do
    if [[ -f "$check_dir/result.txt" ]]; then
        cat "$check_dir/result.txt"; echo
        grep -q '^PASS:' "$check_dir/result.txt"
        exit $?
    fi
    sleep 1
done
kill "$launcher" 2>/dev/null || true
echo "Media check timed out" >&2
exit 1
