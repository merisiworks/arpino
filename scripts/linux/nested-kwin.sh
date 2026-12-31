#!/bin/bash
# Run one check in a private, virtual KWin with no hardware input, shared
# Wayland sockets, or settings and desktop services from the live desktop.
set -euo pipefail
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -m 700 "$work"/{config,cache,data,state,run}
cat > "$work/bus.conf" <<'BUS'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
BUS
export ARPINO_KWIN_OPTION=--no-global-shortcuts HOME="$work"
export ARPINO_KWIN_OUTPUTS="--width 3840 --height 2160"
export DBUS_SYSTEM_BUS_ADDRESS="unix:path=$work/run/no-system-bus"
if [[ ${1:-} == --test-displays ]]; then
    shift
    export ARPINO_KWIN_OUTPUTS="--width 1920 --height 1080 --output-count 2"
fi
if [[ ${1:-} == --test-shortcuts ]]; then
    shift
    # Only pause-check.sh starts a portal, inside this private desktop.
    export ARPINO_KWIN_OPTION='' XDG_CURRENT_DESKTOP=KDE XDG_SESSION_TYPE=wayland
    mkdir -p "$work/data/applications"
    cat > "$work/data/applications/works.merisi.arpino.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Arpino
Exec=/usr/bin/false
Icon=works.merisi.arpino
DESKTOP
    cat > "$work/config/kglobalshortcutsrc" <<'CONFIG'
[works.merisi.arpino]
_k_friendly_name=Arpino
arpino-pause=Ctrl+Alt+Shift+P,,Pause or resume Arpino
CONFIG
fi
env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS -u WAYLAND_SOCKET -u AT_SPI_BUS_ADDRESS \
    XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache" XDG_RUNTIME_DIR="$work/run" \
    XDG_DATA_HOME="$work/data" XDG_STATE_HOME="$work/state" KWIN_SCREENSHOT_NO_PERMISSION_CHECKS=1 \
    GTK_A11Y=none GDK_BACKEND=wayland QT_QPA_PLATFORM=wayland \
    timeout 60 dbus-run-session --config-file="$work/bus.conf" -- bash -eu -c '
        socket=arpino-nested-$$
        kwin_wayland --virtual $ARPINO_KWIN_OUTPUTS --no-lockscreen \
            $ARPINO_KWIN_OPTION --socket "$socket" > "$XDG_RUNTIME_DIR/kwin.log" 2>&1 &
        kwin=$!
        cleanup() {
            kill "$kwin" 2>/dev/null || true
            wait "$kwin" 2>/dev/null || true
        }
        trap cleanup EXIT
        export WAYLAND_DISPLAY="$socket" ARPINO_TEST_KWIN_PID="$kwin"
        for n in {1..100}; do
            if [ -S "$XDG_RUNTIME_DIR/$socket" ] && busctl --user status org.kde.KWin >/dev/null 2>&1; then
                "$@" || { cat "$XDG_RUNTIME_DIR/kwin.log" >&2; exit 1; }
                exit 0
            fi
            sleep 0.1
        done
        cat "$XDG_RUNTIME_DIR/kwin.log" >&2
        exit 1
    ' nested-kwin "$@"
