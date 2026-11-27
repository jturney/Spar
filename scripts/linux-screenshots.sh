#!/bin/sh
# Screenshots of example apps in their Linux windows, light and dark, for looking at by eye.
#
# Run under a display, as CI does:
#   xvfb-run -a -s "-screen 0 1280x860x24" dbus-run-session -- sh scripts/linux-screenshots.sh out
# Needs ImageMagick's `import` and `convert`, and the examples built.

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
    # The first frames are fetched; give the page time to paint and any motion to settle.
    sleep 2
    import -window root "$out/raw.png"
    # The display has no window manager, so the window sits at the top left on black.
    convert "$out/raw.png" -trim +repage "$out/$app-$scheme.png"
    rm "$out/raw.png"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    grep -v '\[Spar\] ready' "$log" >&2 || true
    rm "$log"
    echo "$out/$app-$scheme.png"
}

for app in Workspace Ledger Counter; do
    shoot "$app" light
    shoot "$app" dark
done
