#!/bin/bash
# Exercise the packaged portal client with KDE's actual GlobalShortcuts and
# KGlobalAccel services in a second KWin. The test needs no input devices.
set -euo pipefail
if [[ $1 != --inside ]]; then
    here=$(cd "$(dirname "$0")" && pwd)
    exec "$here/nested-kwin.sh" --test-shortcuts "$here/pause-check.sh" --inside "$(realpath "$1")"
fi
[[ $WAYLAND_DISPLAY == arpino-nested-* && "$XDG_RUNTIME_DIR" == "$HOME/run" && "$ARPINO_KWIN_OPTION" == "" ]]
cd "$XDG_RUNTIME_DIR"
export LC_ALL=C.UTF-8
declare -a pids=()
cleanup() {
    kill "${pids[@]}" 2>/dev/null || true
    wait 2>/dev/null || true
}
trap cleanup EXIT
start() {
    "$1" >"$(basename "$1").log" 2>&1 & pids+=("$!")
    for _ in {1..80}; do
        if busctl --user status "$2" >/dev/null 2>&1; then return 0; fi
        sleep 0.1
    done
    echo "Could not start $2" >&2
    return 1
}
start /usr/lib/xdg-permission-store org.freedesktop.impl.portal.PermissionStore
start /usr/lib/xdg-desktop-portal-kde org.freedesktop.impl.portal.desktop.kde
start /usr/lib/xdg-desktop-portal org.freedesktop.portal.Desktop
for stage in bind restore; do
    "$2" --pause-check "$stage" >result & test_pid=$!
    for _ in {1..80}; do
        if grep -q '"result":"ready"' result; then
            busctl --user call org.kde.kglobalaccel /component/works_merisi_arpino \
                org.kde.kglobalaccel.Component invokeShortcut s arpino-pause
            break
        fi
        kill -0 "$test_pid" 2>/dev/null || break
        sleep 0.1
    done
    wait "$test_pid" || { cat result >&2; exit 1; }
    grep '"result":"passed"' result
done
