#!/bin/bash
# Usage: ./scripts/check-zen.sh [file.jsonlz4]  (with a file: decode it and print counts only)
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
out="$(mktemp -d)/check-zen"
mkdir -p build/ModuleCache
/usr/bin/xcrun swiftc -module-cache-path "$(pwd)/build/ModuleCache" -parse-as-library Browser/Model/Session.swift Browser/Model/SecureStorage.swift Browser/Model/TransferTransaction.swift Browser/Model/ZenImport.swift \
    scripts/check-zen.swift -o "$out"
"$out" "$@"
