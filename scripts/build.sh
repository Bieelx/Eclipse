#!/bin/bash
# Builds the Browser app into build/DerivedData. Usage: ./scripts/build.sh [Debug|Release]
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
exec /usr/bin/xcodebuild -project Browser.xcodeproj -scheme Browser \
    -configuration "${1:-Debug}" -derivedDataPath build/DerivedData build
