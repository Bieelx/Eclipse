#!/bin/bash
# Verifies the passkey byte formats: CBOR, COSE key, authenticator data, client data, RP ID rules
# and an ES256 signature round trip. Never touches the keychain.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
check_dir="$(mktemp -d)"
trap 'rm -rf "$check_dir"' EXIT
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 6 -module-cache-path "$(pwd)/build/ModuleCache" \
    -parse-as-library Browser/Model/WebAuthn.swift scripts/check-passkeys.swift -o "$check_dir/check-passkeys"
"$check_dir/check-passkeys"
