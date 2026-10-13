#!/bin/bash
# Launches the Debug app on a throwaway session, clicks through every tab of the active Space, waits,
# then reports physical footprint for the app and every WebKit process that appeared.
# Usage: ./scripts/measure-memory.sh session.json [settle-seconds]
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
cd "$(dirname "$0")/.."
session="$(mktemp -d)/session.json"; cp "$1" "$session"
tabs=$(/usr/bin/grep -o '"url"' "$session" | /usr/bin/wc -l | /usr/bin/tr -d ' ')
before=$(/bin/ps -axo pid=,comm= | /usr/bin/grep -E "com.apple.WebKit" | /usr/bin/awk '{print $1}' | /usr/bin/sort)
/usr/bin/open -n --env BROWSER_SESSION="$session" --env BROWSER_CYCLE_TABS=1 build/DerivedData/Build/Products/Debug/Browser.app
sleep $(( tabs * 3 + ${2:-15} ))
app=$(/usr/bin/pgrep -n -f "^$PWD/build/DerivedData/Build/Products/Debug/Browser.app/Contents/MacOS/Browser")
after=$(/bin/ps -axo pid=,comm= | /usr/bin/grep -E "com.apple.WebKit" | /usr/bin/awk '{print $1}' | /usr/bin/sort)
new=$(/usr/bin/comm -13 <(echo "$before") <(echo "$after"))
total=0
for pid in $app $new; do
  name=$(/bin/ps -o comm= -p "$pid" | /usr/bin/sed 's#.*/##')
  mb=$(/usr/bin/footprint -p "$pid" 2>/dev/null | /usr/bin/awk '/Footprint:/ {for (i=1;i<=NF;i++) if ($i=="Footprint:") {v=$(i+1); u=$(i+2)}; if (u=="KB") v/=1024; if (u=="GB") v*=1024; print int(v); exit}')
  mb=${mb:-0}; total=$((total + mb))
  printf "%6s MB  %s\n" "$mb" "$name"
done
echo "TOTAL ${total} MB for ${tabs} tabs"
kill "$app"
