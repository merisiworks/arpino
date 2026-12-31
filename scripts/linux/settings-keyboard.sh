#!/bin/bash
# Run the real Qt dialog on the offscreen plugin, with private Swift settings fixtures.
set -euo pipefail
ulimit -c 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
src="$root/platforms/linux/Sources/CArpinoSettings"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -m 700 "$work"/{run,config,cache}
if [ -n "${1:-}" ]; then mkdir -p "$1"; fi
fixture=${2:-}
if [ -z "$fixture" ]; then fixture="$("$here/build.sh" debug | tail -1)/arpino-selftest"; fi
outputs=()
if [ -n "${1:-}" ]; then outputs+=("$1"); fi
read -ra flags <<< "$(pkg-config --cflags --libs Qt6Widgets Qt6DBus Qt6Test)"
c++ -std=c++17 -Wall -Wextra -Werror -fPIC -I"$src" -I"$src/include" "$src"/*.cpp \
    "$here/settings-keyboard.cpp" -o "$work/check" "${flags[@]}"
env -u DISPLAY -u WAYLAND_DISPLAY -u WAYLAND_SOCKET -u DBUS_SESSION_BUS_ADDRESS -u AT_SPI_BUS_ADDRESS \
    QT_QPA_PLATFORM=offscreen QT_STYLE_OVERRIDE=Fusion XDG_RUNTIME_DIR="$work/run" HOME="$work" \
    XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache" \
    timeout 60 "$work/check" "$fixture" "${outputs[@]}"
