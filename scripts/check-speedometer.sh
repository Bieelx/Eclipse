#!/bin/bash
# Runs Speedometer 3.1 in an optimized Debug build with a throwaway session and prints the score.
# Compare with a bare WKWebView on the same Mac; close other heavy apps first. Needs network.
# Usage: ITERATIONS=10 ./scripts/check-speedometer.sh [app arguments, e.g. -settings.blockTrackers 0]
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
/usr/bin/xcodebuild -project Browser.xcodeproj -scheme Browser -configuration Debug \
    -derivedDataPath build/BenchData CLANG_MODULES_CACHE_PATH="$(pwd)/build/ModuleCache" \
    SWIFT_OPTIMIZATION_LEVEL=-O OTHER_SWIFT_FLAGS="-Xfrontend -disable-sandbox" build > build/bench-build.log 2>&1 \
    || { tail -20 build/bench-build.log; exit 1; }
run_dir="$(mktemp -d)"
trap 'rm -rf "$run_dir"' EXIT
cp scripts/fixtures/ui-session.json "$run_dir/session.json"
open -n -W --env BROWSER_SESSION="$run_dir/session.json" --env BROWSER_SPEEDOMETER="$run_dir/score.txt" \
    --env BROWSER_SPEEDOMETER_ITERATIONS="${ITERATIONS:-10}" build/BenchData/Build/Products/Debug/Eclipse.app --args "$@"
echo "Speedometer 3.1: $(cat "$run_dir/score.txt")"
