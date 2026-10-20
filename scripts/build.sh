#!/bin/bash
# Builds Eclipse into build/DerivedData, or packs a Release build into a DMG.
#
#   ./scripts/build.sh                 Debug build
#   ./scripts/build.sh Release         Release build
#   ./scripts/build.sh dmg             Release build + dist/Eclipse-<version>.dmg (drag to Applications)
#   ./scripts/build.sh dmg 3.1         same, after setting the version to 3.1 (build number +1)
#   ./scripts/build.sh version 3.1     only set the version (build number +1)
#
# The installed app is independent of this folder; your data lives in ~/Library/Application Support/Browser.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
project=Browser.xcodeproj/project.pbxproj

build() {
    mkdir -p build/ModuleCache
    /usr/bin/xcodebuild -project Browser.xcodeproj -scheme Browser \
        -configuration "$1" -derivedDataPath build/DerivedData \
        CLANG_MODULES_CACHE_PATH="$(pwd)/build/ModuleCache" \
        OTHER_SWIFT_FLAGS="-Xfrontend -disable-sandbox" build
}

set_version() {
    [[ "$1" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "Version must look like 3.1 or 3.1.2, got “$1”" >&2; exit 1; }
    local number
    number=$(grep -m1 -o 'CURRENT_PROJECT_VERSION = [0-9]*' "$project" | grep -o '[0-9]*$')
    sed -i '' -E "s/MARKETING_VERSION = [^;]*;/MARKETING_VERSION = $1;/; s/CURRENT_PROJECT_VERSION = [0-9]*;/CURRENT_PROJECT_VERSION = $((number + 1));/" "$project"
    echo "Version $1 (build $((number + 1)))"
}

dmg() {
    mkdir -p build
    build Release > build/package-build.log 2>&1 || { tail -40 build/package-build.log; echo "Build failed; full log: build/package-build.log" >&2; exit 1; }
    local app=build/DerivedData/Build/Products/Release/Eclipse.app version dmg
    version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
    /usr/bin/codesign --verify --strict "$app"
    stage="$(mktemp -d)"
    trap 'rm -rf "$stage"' EXIT  # global: the trap runs after this function returns
    cp -R "$app" "$stage/"
    ln -s /Applications "$stage/Applications"
    mkdir -p dist
    dmg="dist/Eclipse-$version.dmg"
    rm -f "$dmg"
    hdiutil create -volname "Eclipse $version" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null 2>&1
    hdiutil verify "$dmg" >/dev/null 2>&1
    echo "$(pwd)/$dmg"
}

case "${1:-Debug}" in
    dmg) [[ -n "${2:-}" ]] && set_version "$2"; dmg ;;
    version) set_version "${2:?Usage: ./scripts/build.sh version 3.1}" ;;
    Debug|Release) build "${1:-Debug}" ;;
    *) echo "Unknown option “$1”. Use Debug, Release, dmg [version] or version <version>." >&2; exit 1 ;;
esac
