#!/bin/bash
# Launches a packaged app and checks that it opens a window and keeps running without the host
# reporting a problem: its page, renderer and plugins load from inside the package. It quits the
# app afterwards. Briefly shows the window.
#
#   scripts/check-app.sh <Product> [--start-link <path>] [--extension <id>] [--app-id <id>]
#
#   --start-link <path>   Opens the app at a deep link, as SPAR_START_LINK does.
#   --extension <id>      Also checks that the app runs that extension's helper from its package.
#                         Linux only.
#   --app-id <id>         The Flatpak's identifier (default: dev.spar.examples.<Product>). Linux
#                         only.
#
# On macOS it runs `.build/apps/<Product>.app` (scripts/package-macos.sh). On Linux it installs
# `.build/apps/<Product>.flatpak` (scripts/package-linux.sh) for the user and runs it with fresh
# data; it needs an X display, as xvfb-run gives, a D-Bus session, xprop and xwininfo.

set -euo pipefail
cd "$(dirname "$0")/.."

usage="usage: scripts/check-app.sh <Product> [--start-link <path>] [--extension <id>] [--app-id <id>]"
product=""
start_link=""
extension=""
app_id=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --start-link) start_link=${2:?}; shift 2 ;;
        --extension) extension=${2:?}; shift 2 ;;
        --app-id) app_id=${2:?}; shift 2 ;;
        -*) echo "$usage" >&2; exit 1 ;;
        *) product=$1; shift ;;
    esac
done
[[ -n $product ]] || { echo "$usage" >&2; exit 1; }
app_id=${app_id:-dev.spar.examples.$product}

log=$(mktemp)
pid=""
trap '[[ -z $pid ]] || kill $pid 2>/dev/null || true' EXIT

fail() {
    echo "check: $*" >&2
    cat "$log" >&2
    exit 1
}

# Fails if the host reported a problem.
check_log() {
    if grep -q "\[Spar\] \(error\|warning\)" "$log"; then
        fail "$product reported problems:"
    fi
}

if [[ $(uname) == Darwin ]]; then
    [[ -z $extension ]] || { echo "check: --extension is checked on Linux only" >&2; exit 1; }
    app=".build/apps/$product.app"
    [[ -d $app ]] || { echo "check: $app isn't built; run scripts/package-macos.sh $product" >&2; exit 1; }
    if [[ -n $start_link ]]; then
        SPAR_START_LINK=$start_link "$app/Contents/MacOS/$product" 2>"$log" &
    else
        "$app/Contents/MacOS/$product" 2>"$log" &
    fi
    pid=$!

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
    [[ $(windows) -gt 0 ]] || fail "$product opened no window"
    # Long enough for the page to load, say hello, and render with its plugins.
    sleep 4
    kill -0 $pid 2>/dev/null || fail "$product quit"
    check_log
    echo "check: $product opened its window and ran with no problems reported"
    exit 0
fi

bundle=".build/apps/$product.flatpak"
[[ -f $bundle ]] || { echo "check: $bundle isn't built; run scripts/package-linux.sh $product" >&2; exit 1; }
flatpak install --user --noninteractive --reinstall --bundle "$bundle" >/dev/null ||
    fail "$bundle couldn't be installed"
# Fresh data, as on a first launch: no saved windows, and no extensions installed by the user.
rm -rf "$HOME/.var/app/$app_id"
environment=(--env=SPAR_REPORT_READY=1)
[[ -z $start_link ]] || environment+=(--env=SPAR_START_LINK="$start_link")
flatpak run "${environment[@]}" "$app_id" 2>"$log" &
pid=$!
trap 'flatpak kill "$app_id" 2>/dev/null || true; kill $pid 2>/dev/null || true' EXIT

# The host reports when the page has drawn its first frames.
for _ in $(seq 1 180); do
    grep -q "\[Spar\] ready" "$log" && break
    kill -0 $pid 2>/dev/null || fail "$product quit before its page was ready"
    sleep 0.5
done
grep -q "\[Spar\] ready" "$log" || fail "$product's page wasn't ready in 90 seconds"
sleep 4
kill -0 $pid 2>/dev/null || fail "$product quit"

# Its windows, by the class X11 knows the app by, and the icon the desktop shows for them, which
# GTK loads from the package's icon theme.
windows=$(xwininfo -root -tree | sed -n "s/^ *\(0x[0-9a-f]*\) .*(\"$product\" \"$product\").*/\1/p")
[[ -n $windows ]] || fail "$product opened no window"
icon=false
for window in $windows; do
    xprop -id "$window" _NET_WM_ICON 2>/dev/null | grep -q "_NET_WM_ICON(CARDINAL) =" && icon=true
done
$icon || fail "$product's window has no icon"

running=""
if [[ -n $extension ]]; then
    helper="/app/lib/$product/extensions/$extension.sparextension/"
    pgrep -f "^$helper" >/dev/null || fail "$product isn't running its $extension extension from $helper"
    running=", ran its $extension extension,"
fi
check_log
echo "check: $product opened its window with its icon$running and ran with no problems reported"
