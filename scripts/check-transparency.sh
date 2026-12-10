#!/bin/bash
# Real WebKit check: automatic clearing, an opaque exception, and persistence across relaunch.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
dir="$(mktemp -d)"
port=18932
# ponytail: fixed 12 s startup ceiling; use a page-ready handshake if slower hosts need more.
delay="${BROWSER_TRANSPARENCY_DELAY:-12}"
mkdir "$dir/site"
cat > "$dir/site/index.html" <<'HTML'
<!doctype html><title>Transparency check</title>
<style>html,body{margin:0;background:rgb(10,12,14)} #panel,#other{width:100%;height:60vh;background:rgb(32,38,44)} #other{background:rgb(45,50,55)}</style>
<div id="panel">Restore this panel</div><div id="other">Keep this transparent</div>
HTML
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$dir/site" >/dev/null 2>&1 &
server=$!
trap 'kill "$server"; rm -rf "${dir:?}"' EXIT
sleep 1
tab=33FA0C5A-1AAE-40FB-8A09-07B59FBA3131 space=11FA0C5A-1AAE-40FB-8A09-07B59FBA3131
cat > "$dir/session.json" <<JSON
{"spaces":[{"name":"Check","pinned":[],"tabs":[{"id":"$tab","url":"http://127.0.0.1:$port/","title":"Check"}],"id":"$space","hue":0.6,"selectedTabID":"$tab"}],"sidebarVisible":true,"activeSpaceID":"$space"}
JSON
app=build/DerivedData/Build/Products/Debug/Eclipse.app
read_colors="[getComputedStyle(document.querySelector('#panel')).backgroundColor,getComputedStyle(document.querySelector('#other')).backgroundColor].join('|')"
/usr/bin/open -n -W --env BROWSER_SESSION="$dir/session.json" --env BROWSER_SNAPSHOT="$dir/automatic.png" \
    --env BROWSER_SNAPSHOT_DELAY="$delay" --env BROWSER_SEETHROUGH=1 --env BROWSER_EVAL="$read_colors" "$app"
[[ "$(cat "$dir/automatic.png.eval.txt")" == 'rgba(0, 0, 0, 0)|rgba(0, 0, 0, 0)' ]]
/usr/bin/open -n -W --env BROWSER_SESSION="$dir/session.json" --env BROWSER_SNAPSHOT="$dir/picked.png" \
    --env BROWSER_SNAPSHOT_DELAY="$delay" --env BROWSER_ZAP=1 --env BROWSER_ZAP_MODE=solid \
    --env BROWSER_EVAL="const el=document.querySelector('#panel'); el.dispatchEvent(new MouseEvent('mouseover',{bubbles:true})); el.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true})); $read_colors" "$app"
/usr/bin/open -n -W --env BROWSER_SESSION="$dir/session.json" --env BROWSER_SNAPSHOT="$dir/restored.png" \
    --env BROWSER_SNAPSHOT_DELAY="$delay" --env BROWSER_EVAL="$read_colors" "$app"
for stage in picked restored; do
    actual="$(cat "$dir/$stage.png.eval.txt")"
    [[ "$actual" == 'rgb(32, 38, 44)|rgba(0, 0, 0, 0)' ]] || { echo "FAIL $stage: $actual"; exit 1; }
done
# Reversing the exception must remove the live inline override as well as its saved selector.
/usr/bin/open -n -W --env BROWSER_SESSION="$dir/session.json" --env BROWSER_SNAPSHOT="$dir/reversed.png" \
    --env BROWSER_SNAPSHOT_DELAY="$delay" --env BROWSER_ZAP=1 --env BROWSER_ZAP_MODE=seeThrough \
    --env BROWSER_EVAL="const el=document.querySelector('#panel'); el.dispatchEvent(new MouseEvent('mouseover',{bubbles:true})); el.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true})); $read_colors" "$app"
[[ "$(cat "$dir/reversed.png.eval.txt")" == 'rgba(0, 0, 0, 0)|rgba(0, 0, 0, 0)' ]]
echo 'PASS: automatic transparency, opaque exception, persistence, and reversing the exception'
