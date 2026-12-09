#!/bin/bash
# Requires a generated release directory. Uses a unique disposable host ID; never installs anything.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
release_dir="${1:-dist/release-0.9.0}"
check_dir="$(mktemp -d)"
server_pid=""
cleanup() {
    if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi
    rm -rf "$check_dir"
}
trap cleanup EXIT
framework=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64
xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$(pwd)/build/ModuleCache" \
    -F "$framework" -framework Sparkle -Xlinker -rpath -Xlinker "$(pwd)/$framework" \
    scripts/check-updater.swift -o "$check_dir/probe"
mkdir -p "$check_dir/Probe.app/Contents/MacOS"
cp /usr/bin/true "$check_dir/Probe.app/Contents/MacOS/Eclipse"
python3 - "$check_dir/Probe.app" <<'PY'
import plistlib, sys, uuid
from pathlib import Path
p=Path('build/DerivedData/Build/Products/Release/Eclipse.app/Contents/Info.plist')
d=plistlib.loads(p.read_bytes())
d.update(CFBundleIdentifier='local.browser.update-probe.'+str(uuid.uuid4()), CFBundleVersion='18', SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False)
(Path(sys.argv[1])/'Contents/Info.plist').write_bytes(plistlib.dumps(d))
PY
codesign --force --sign - "$check_dir/Probe.app" >/dev/null 2>&1
mkdir -p "$check_dir/feed"
cp "$release_dir/appcast.xml" "$check_dir/feed/appcast.xml"
python3 - "$check_dir/feed" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1])
s=(p/'appcast.xml').read_text()
assert '<title>Eclipse</title>' in s
(p/'invalid.xml').write_text(s.replace('<title>Eclipse</title>', '<title>Altered</title>', 1))
PY
python3 - "$check_dir/port" "$check_dir/feed" <<'PY' > "$check_dir/server.log" 2>&1 &
from functools import partial
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from pathlib import Path
import sys
server=ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=sys.argv[2]))
Path(sys.argv[1]).write_text(str(server.server_address[1]))
server.serve_forever()
PY
server_pid=$!
for ((i=0;i<20;i++)); do [[ -f "$check_dir/port" ]] && break; sleep 0.1; done
port=$(cat "$check_dir/port")
expected=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' build/DerivedData/Build/Products/Release/Eclipse.app/Contents/Info.plist)
"$check_dir/probe" "$check_dir/Probe.app" "http://127.0.0.1:$port/appcast.xml" "$expected"
"$check_dir/probe" "$check_dir/Probe.app" "http://127.0.0.1:$port/invalid.xml" reject
