#!/bin/bash
# Build first. Runs with disposable history and tabs.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
open -n -W --env BROWSER_SESSION="$check_dir/session.json" \
    --env BROWSER_INTERACTION_CHECK="$check_dir/result.txt" \
    build/DerivedData/Build/Products/Debug/Eclipse.app &
launcher=$!
for ((i=0; i<30; i++)); do
    if [[ -f "$check_dir/result.txt" ]]; then
        cat "$check_dir/result.txt"
        grep -q '^PASS:' "$check_dir/result.txt"
        exit $?
    fi
    sleep 1
done
kill "$launcher" 2>/dev/null || true
echo "Interaction check timed out" >&2
exit 1
