#!/bin/bash
# Run after scripts/build.sh. Removes an element in a throwaway session, then relaunches and checks
# that it stays hidden while its siblings don't.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
dir="$(mktemp -d)"
port=18931
mkdir "$dir/site"
echo '<!doctype html><title>Zap</title><main><p>keep</p><div class="ad">one</div><div class="ad">two</div></main>' > "$dir/site/index.html"
/opt/homebrew/bin/python3 -m http.server $port --bind 127.0.0.1 --directory "$dir/site" >/dev/null 2>&1 &
server=$!
trap 'kill $server; rm -rf "${dir:?}"' EXIT
sleep 1
tab=33FA0C5A-1AAE-40FB-8A09-07B59FBA3131 space=11FA0C5A-1AAE-40FB-8A09-07B59FBA3131
echo "{\"spaces\":[{\"name\":\"P\",\"pinned\":[],\"tabs\":[{\"id\":\"$tab\",\"url\":\"http://127.0.0.1:$port/\",\"title\":\"Zap\"}],\"id\":\"$space\",\"hue\":0.6,\"selectedTabID\":\"$tab\"}],\"sidebarVisible\":true,\"activeSpaceID\":\"$space\"}" > "$dir/session.json"
app=build/DerivedData/Build/Products/Debug/Eclipse.app
/usr/bin/open -n -W --env BROWSER_SESSION="$dir/session.json" --env BROWSER_SNAPSHOT="$dir/1.png" \
    --env BROWSER_SNAPSHOT_DELAY=5 --env BROWSER_ZAP=1 \
    --env BROWSER_EVAL="const el=document.querySelectorAll('.ad')[1]; el.dispatchEvent(new MouseEvent('mouseover',{bubbles:true})); el.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true})); getComputedStyle(el).display" "$app"
/usr/bin/open -n -W --env BROWSER_SESSION="$dir/session.json" --env BROWSER_SNAPSHOT="$dir/2.png" \
    --env BROWSER_SNAPSHOT_DELAY=4 \
    --env BROWSER_EVAL="[...document.querySelectorAll('main > *')].map(e=>getComputedStyle(e).display).join(',')" "$app"
picked="$(cat "$dir/1.png.eval.txt")" reloaded="$(cat "$dir/2.png.eval.txt")"
[[ "$picked" == none && "$reloaded" == block,block,none ]] || { echo "FAIL: picked=$picked reloaded=$reloaded"; exit 1; }
echo "zap checks passed: pick hides, rule saved, reapplied after relaunch"
