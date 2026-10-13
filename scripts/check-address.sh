#!/bin/bash
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
out="$(mktemp -d)/check-address"
mkdir -p build/ModuleCache
/usr/bin/xcrun swiftc -module-cache-path "$(pwd)/build/ModuleCache" -parse-as-library Browser/Model/AddressInput.swift scripts/check-address.swift -o "$out"
"$out"
