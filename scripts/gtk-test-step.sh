#!/bin/sh
# Runs one GTK test filter under Xvfb and a private session bus, and if it has not finished
# after DEADLINE seconds, records every thread's backtrace of the test process (and of the
# WebKit helper processes) before killing it.
#
# A healthy run prints nothing extra. A hang is rare and leaves no trace of where it stalled, so
# the backtraces go to the log and to gtk-hang-stacks/, which CI uploads.
#
# The deadline is also the fast-fail: swift-testing's .timeLimit only takes whole minutes, so it
# can't stop a hang sooner than a minute, while every healthy GTK step finishes in under ten
# seconds. Failing at DEADLINE costs far less than the step's 150 s outer limit.
#
# Usage: scripts/gtk-test-step.sh DEADLINE FILTER
set -u

deadline=$1
filter=$2
out=gtk-hang-stacks

xvfb-run -a dbus-run-session -- stdbuf -oL -eL swift test --skip-build --filter "$filter" &
pid=$!

(
    elapsed=0
    while [ "$elapsed" -lt "$deadline" ]; do
        sleep 1
        kill -0 "$pid" 2>/dev/null || exit 0
        elapsed=$((elapsed + 1))
    done

    echo "##[error]GTK step '$filter' still running after ${deadline}s; recording its stacks"
    mkdir -p "$out"
    name=$(printf '%s' "$filter" | tr -c 'A-Za-z0-9' '_')
    {
        echo "== processes"
        ps -eLo pid,ppid,tid,stat,wchan:32,args | grep -v "ps -eLo"
        for target in $(pgrep -f 'xctest|swiftpm-testing-helper|PackageTests|WebKit(Web|Network|GPU)Process'); do
            [ "$target" = "$$" ] && continue
            echo
            echo "== backtrace of $target: $(tr '\0' ' ' < /proc/"$target"/cmdline | cut -c1-200)"
            if command -v lldb >/dev/null; then
                timeout 20 lldb --batch -p "$target" -o 'thread backtrace all' -o detach 2>&1
            elif command -v gdb >/dev/null; then
                timeout 20 gdb -p "$target" -batch -ex 'thread apply all bt' 2>&1
            else
                echo "no lldb or gdb to attach with"
            fi
        done
    } > "$out/$name.txt" 2>&1
    cat "$out/$name.txt"
    pkill -TERM -P "$pid" 2>/dev/null
    kill -TERM "$pid" 2>/dev/null
    sleep 5
    pkill -KILL -f 'xctest|swiftpm-testing-helper|PackageTests|WebKit(Web|Network|GPU)Process' 2>/dev/null
    kill -KILL "$pid" 2>/dev/null
    : > "$out/.timed-out-$name"
) &
watcher=$!

wait "$pid"
status=$?
wait "$watcher" 2>/dev/null
if [ -e "$out/.timed-out-$(printf '%s' "$filter" | tr -c 'A-Za-z0-9' '_')" ]; then
    exit 124
fi
exit "$status"
