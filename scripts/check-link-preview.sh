#!/bin/bash
# Build first. Runs trusted click/hold events against a local HTML fixture in a throwaway session.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
app="${BROWSER_CHECK_APP:-build/DerivedData/Build/Products/Debug/Eclipse.app}"
trap 'rm -rf "$check_dir"' EXIT
open -n -W --env BROWSER_SESSION="$check_dir/session.json" \
    --env BROWSER_LINK_PREVIEW_CHECK="$check_dir/result.txt" \
    "$app" &
launcher=$!
for ((i=0; i<45; i++)); do
    if [[ -f "$check_dir/result.txt" ]]; then
        cat "$check_dir/result.txt"
        grep -q '^PASS:' "$check_dir/result.txt"
        exit $?
    fi
    sleep 1
done
kill "$launcher" 2>/dev/null || true
echo "Link preview check timed out" >&2
exit 1
