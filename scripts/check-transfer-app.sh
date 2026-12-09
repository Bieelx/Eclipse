#!/bin/bash
# Requires Debug build. Both processes use disposable data and never access the real vault.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
app=build/DerivedData/Build/Products/Debug/Eclipse.app
for mode in normal locked; do
    mkdir -p "$check_dir/$mode"
    if [[ "$mode" == locked ]]; then
        printf 'synthetic corrupt vault' > "$check_dir/$mode/Passwords.bin"
        locked=1
    else
        locked=0
    fi
    open -n -W --env BROWSER_SESSION="$check_dir/$mode/session.json" \
        --env BROWSER_TRANSFER_CHECK="$check_dir/$mode/result.txt" \
        --env BROWSER_TRANSFER_LOCKED="$locked" "$app" &
    launcher=$!
    for ((i=0; i<30; i++)); do
        [[ -f "$check_dir/$mode/result.txt" ]] && break
        sleep 1
    done
    if [[ ! -f "$check_dir/$mode/result.txt" ]]; then
        kill "$launcher" 2>/dev/null || true
        echo 'Transfer integration timed out' >&2
        exit 1
    fi
    cat "$check_dir/$mode/result.txt"
    grep -q '^PASS:' "$check_dir/$mode/result.txt"
    wait "$launcher"
done
