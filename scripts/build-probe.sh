#!/bin/bash
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
if [[ "${1:-}" != "--clt" ]]; then
    exec /usr/bin/xcodebuild -project Browser.xcodeproj -scheme PasswordProbe \
        -configuration Debug -derivedDataPath build/DerivedData build
fi
# Explicit fallback for diagnostics only. This does not validate the Xcode project.
probe_sdk="${PROBE_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
probe_arch="$(/usr/bin/uname -m)"
probe_bundle="build/PasswordProbe.app/Contents"
mkdir -p "$probe_bundle/MacOS" "$probe_bundle/Resources"
cp PasswordProbe/Info.plist "$probe_bundle/Info.plist"
cp -R PasswordProbe/Fixtures "$probe_bundle/Resources/"
xcrun swiftc -swift-version 6 -parse-as-library -sdk "$probe_sdk" \
    -target "${probe_arch}-apple-macosx26.0" PasswordProbe/PasswordProbeApp.swift \
    -o "$probe_bundle/MacOS/PasswordProbe"
codesign --force --sign - build/PasswordProbe.app
