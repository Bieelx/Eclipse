#!/bin/bash
# Verifies two-factor codes, CSV parsing and login host matching.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 6 -module-cache-path "$(pwd)/build/ModuleCache" \
    -parse-as-library Browser/Model/OneTimeCodes.swift scripts/check-passwords.swift -o "$check_dir/check-passwords"
"$check_dir/check-passwords"
