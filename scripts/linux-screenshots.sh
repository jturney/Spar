#!/bin/sh
# Screenshots of example apps in their Linux windows, light and dark, for looking at by eye.
#
# Run under a display, as CI does:
#   xvfb-run -a -s "-screen 0 1280x860x24" dbus-run-session -- sh scripts/linux-screenshots.sh out
# Needs ImageMagick's `import` and `convert`, and the examples built. With Metacity installed, each
# window gets a title bar in the shot's theme and becomes active, as on a desktop, so the menus
# that follow the active window show too.

set -eu
out=${1:-screenshots}
mkdir -p "$out"
bin=$(swift build --show-bin-path)

shoot() {
    app=$1
    scheme=$2
    log=$(mktemp)
    if [ "$scheme" = dark ]; then theme=Adwaita:dark; else theme=Adwaita; fi
    # Workspace starts on a station, so its form, chart and table show.
    if [ "$app" = Workspace ]; then link='[{"station":{"_0":3}}]'; else link=; fi
    wm=
    if command -v metacity >/dev/null 2>&1; then
        GTK_THEME=$theme metacity --sm-disable >/dev/null 2>&1 &
        wm=$!
        sleep 1
    fi
    # As on a typical desktop: the container sets no locale of its own.
    LANG=en_US.UTF-8 GTK_THEME=$theme SPAR_REPORT_READY=1 SPAR_START_LINK=$link \
        XDG_STATE_HOME=$(mktemp -d) \
        "$bin/$app" 2>"$log" &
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
    if [ -n "$wm" ] && command -v xdotool >/dev/null 2>&1; then
        echo "$app: active window before: $(xdotool getactivewindow 2>&1 || true); the app's: $(xdotool search --pid "$pid" 2>&1 | tr '\n' ' ')" >&2
        for window in $(xdotool search --onlyvisible --pid "$pid" 2>/dev/null); do
            xdotool windowactivate --sync "$window" 2>&1 >&2 || true
        done
        echo "$app: active window after: $(xdotool getactivewindow 2>&1 || true)" >&2
    fi
    # The first frames are fetched; give the page time to paint and any motion to settle.
    sleep 2
    import -window root "$out/raw.png"
    # The window sits on the display's black background.
    convert "$out/raw.png" -trim +repage "$out/$app-$scheme.png"
    rm "$out/raw.png"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    if [ -n "$wm" ]; then
        kill "$wm"
        wait "$wm" 2>/dev/null || true
    fi
    grep -v '\[Spar\] ready' "$log" >&2 || true
    rm "$log"
    echo "$out/$app-$scheme.png"
}

for app in Workspace Ledger Counter; do
    shoot "$app" light
    shoot "$app" dark
done
