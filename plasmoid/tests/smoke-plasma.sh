#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Load the applet with Plasma and check the live data connection.
set -eu
package=$(CDPATH='' cd -- "$(dirname -- "$0")/../package" && pwd)
profile=$(mktemp -d)
export XDG_RUNTIME_DIR="$profile/run" XDG_CONFIG_HOME="$profile/config"
export XDG_DATA_HOME="$profile/data" XDG_CACHE_HOME="$profile/cache" XDG_STATE_HOME="$profile/state"
mkdir -m 700 "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME"
collector="$package/contents/code/netwatchd.py"

cleanup() {
    python3 "$collector" stop >/dev/null
    if [ -f "$XDG_RUNTIME_DIR/netwatch/daemon.lock" ]; then
        flock -w 5 "$XDG_RUNTIME_DIR/netwatch/daemon.lock" true
    fi
    rm -rf -- "$profile"
}
trap cleanup EXIT
export QT_QUICK_BACKEND=software QT_QPA_PLATFORM=xcb
# Use totals only. This test does not need process names or DNS requests.
python3 "$collector" ensure --config '{"attribution":"totals"}' >/dev/null
for mode in planar horizontal; do
    log="$profile/$mode.log"
    set -- -f "$mode" -s 600x720
    if [ "$mode" = horizontal ]; then
        set -- -c org.kde.panel -f horizontal -l topedge -s 800x64
    fi
    result=0
    xvfb-run -a dbus-run-session -- timeout 5s plasmoidviewer -a "$package" "$@" >"$log" 2>&1 || result=$?
    if [ "$result" != 124 ] || ! grep -q 'View QML loaded' "$log" ||
       grep -q 'error when loading applet.*netwatch' "$log" ||
       grep -F "$package/contents/ui/" "$log" | grep -E 'TypeError|ReferenceError|Binding loop|Cannot assign|Unable to assign'; then
        cat "$log" >&2
        exit 1
    fi
done
test -s "$XDG_RUNTIME_DIR/netwatch/live.json"
echo "Plasma loaded the desktop and panel views."
