#!/bin/bash
# Run after scripts/build.sh; verifies the language preference and shipped translations.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 6 -module-cache-path "$(pwd)/build/ModuleCache" \
    -parse-as-library Browser/Model/BrowserLanguage.swift scripts/check-language.swift \
    -o "$check_dir/check-language"
"$check_dir/check-language"
