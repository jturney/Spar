#!/bin/bash
# Launches a packaged app from `.build/apps/` and checks that it opens a window and keeps running
# without the host reporting a problem: its page, renderer and plugins load from inside the
# bundle. It quits the app afterwards. Briefly shows the window.
#
#   scripts/check-app.sh <Product>

set -euo pipefail
cd "$(dirname "$0")/.."

product=${1:?usage: scripts/check-app.sh <Product>}
app=".build/apps/$product.app"
[[ -d $app ]] || { echo "check: $app isn't built; run scripts/package-macos.sh $product" >&2; exit 1; }

log=$(mktemp)
"$app/Contents/MacOS/$product" 2>"$log" &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT

# A window owned by the process, found without screen-recording permission.
windows() {
    swift -e "
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
print(list.filter { (\$0[kCGWindowOwnerPID as String] as? Int32) == $pid && (\$0[kCGWindowLayer as String] as? Int) == 0 }.count)
" 2>/dev/null || echo 0
}

for _ in $(seq 1 30); do
    [[ $(windows) -gt 0 ]] && break
    kill -0 $pid 2>/dev/null || break
    sleep 0.5
done
[[ $(windows) -gt 0 ]] || { echo "check: $product opened no window" >&2; cat "$log" >&2; exit 1; }
# Long enough for the page to load, say hello, and render with its plugins.
sleep 4
kill -0 $pid 2>/dev/null || { echo "check: $product quit" >&2; cat "$log" >&2; exit 1; }
if grep -q "\[Spar\] \(error\|warning\)" "$log"; then
    echo "check: $product reported problems:" >&2
    cat "$log" >&2
    exit 1
fi
echo "check: $product opened its window and ran with no problems reported"
