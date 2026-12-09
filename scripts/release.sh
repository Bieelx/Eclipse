#!/bin/bash
# Prepare a signed release; publication is a separate, explicit gh release create command.
# Usage: scripts/release.sh [version already configured in the project]
# Signing key stays in login Keychain, account local.browser.Browser.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
./scripts/build.sh dmg
app=build/DerivedData/Build/Products/Release/Eclipse.app
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
if [[ -n "${1:-}" && "$1" != "$version" ]]; then
    echo "Configured version $version does not match requested version $1" >&2
    exit 1
fi
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/codesign -d --entitlements :- "$app" > build/release-entitlements.plist 2>/dev/null
/usr/bin/python3 - <<'CHECK'
import plistlib
with open('build/release-entitlements.plist', 'rb') as source:
    assert not plistlib.load(source).get('com.apple.security.get-task-allow', False), 'Release allows debugging'
CHECK
tools=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin
[[ -x "$tools/generate_appcast" ]] || { echo 'Sparkle tools missing from resolved package' >&2; exit 1; }
embedded_key=$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$app/Contents/Info.plist")
public_key=$("$tools/generate_keys" --account local.browser.Browser -p)
[[ "$embedded_key" == "$public_key" ]] || { echo 'Signing key differs from embedded update key' >&2; exit 1; }
release_dir="dist/release-$version"
mkdir -p "$release_dir"
[[ ! -e "$release_dir/appcast.xml" ]] || { echo 'Release directory already contains an appcast; use a new version or review existing artifacts' >&2; exit 1; }
cp "dist/Eclipse-$version.dmg" "$release_dir/"
"$tools/generate_appcast" --account local.browser.Browser \
    --download-url-prefix "https://github.com/Bieelx/Eclipse/releases/download/v$version/" \
    --link 'https://github.com/Bieelx/Eclipse' \
    "$release_dir"
"$tools/sign_update" --account local.browser.Browser --verify "$release_dir/appcast.xml"
xcrun swift -module-cache-path "$(pwd)/build/ModuleCache" scripts/check-update.swift \
    "$app" "$release_dir/appcast.xml" "$release_dir/Eclipse-$version.dmg"
(cd "$release_dir" && shasum -a 256 "Eclipse-$version.dmg" appcast.xml > SHA256SUMS)
echo "Prepared $release_dir (signed appcast and update archive)"
