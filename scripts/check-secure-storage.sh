#!/bin/bash
# Verifies at-rest encryption (seal/open) with a throwaway key; never touches the keychain.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 6 -module-cache-path "$(pwd)/build/ModuleCache" \
    -parse-as-library Browser/Model/SecureStorage.swift Browser/Model/TransferTransaction.swift scripts/check-secure-storage.swift \
    -o "$check_dir/check-secure-storage"
"$check_dir/check-secure-storage"
