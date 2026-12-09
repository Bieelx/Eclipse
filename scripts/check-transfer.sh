#!/bin/bash
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 6 -module-cache-path "$(pwd)/build/ModuleCache" -parse-as-library \
  Browser/Model/OneTimeCodes.swift Browser/Model/Credential.swift Browser/Model/Session.swift Browser/Model/SecureStorage.swift \
  Browser/Model/ProfileTransfer.swift Browser/Model/TransferTransaction.swift scripts/check-transfer.swift \
  -o "$check_dir/check-transfer"
"$check_dir/check-transfer"
