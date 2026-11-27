#!/bin/sh
# Screenshots of example apps in their macOS windows, for looking at by eye. An app follows the
# system's appearance, so each is taken once, in the current one, and named for it.
#
#   sh scripts/macos-screenshots.sh out
#
# Each app comes to the front for a few seconds while its window is captured, since Stage
# Manager shows a background app's window only as a thumbnail; don't type meanwhile. The
# capture needs Screen Recording permission for the terminal. The examples must be built.

set -eu
out=${1:-screenshots}
mkdir -p "$out"
bin=$(swift build --show-bin-path)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The app's largest on-screen window, as "<window number>".
cat >"$work/window.swift" <<'EOF'
import CoreGraphics
import Foundation

let pid = Int32(CommandLine.arguments[1]) ?? 0
let windows =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let area = { (window: [String: Any]) -> Double in
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
}
let largest = windows.filter {
    $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
}.max { area($0) < area($1) }
if let number = largest?[kCGWindowNumber as String] as? Int { print(number) }
EOF
swiftc -O "$work/window.swift" -o "$work/window"

shoot() {
    app=$1
    scheme=$2
    log="$work/$app-$scheme.log"
    # Workspace starts on a station, so its form, chart and table show.
    if [ "$app" = Workspace ]; then link='[{"station":{"_0":3}}]'; else link=; fi
    SPAR_REPORT_READY=1 SPAR_START_LINK=$link "$bin/$app" 2>"$log" &
    pid=$!
    ready=no
    for _ in $(seq 1 150); do
        if grep -q '\[Spar\] ready' "$log"; then
            ready=yes
            break
        fi
        sleep 0.1
    done
    if [ "$ready" = no ]; then
        echo "$app never became ready:" >&2
        cat "$log" >&2
        kill "$pid" 2>/dev/null || true
        exit 1
    fi
    osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true"
    # Give the page time to paint, any motion to settle, and Stage Manager to bring the window in.
    sleep 3
    window=$("$work/window" "$pid")
    if [ -z "$window" ]; then
        echo "$app has no window on screen" >&2
        kill "$pid"
        exit 1
    fi
    screencapture -o -x -l "$window" "$out/$app-$scheme.png"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    grep -v '\[Spar\] ready' "$log" >&2 || true
    echo "$out/$app-$scheme.png"
}

if [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ]; then
    scheme=dark
else
    scheme=light
fi
for app in Workspace Ledger Counter; do
    shoot "$app" "$scheme"
done
