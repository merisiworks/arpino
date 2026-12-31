#!/bin/bash
# build.sh [debug|release]   builds Arpino, its Settings window and its self-test.
# Needs Swift 6.4 on PATH and the headers of wayland-client, xkbcommon, atspi-2, Qt6Widgets, Qt6DBus, pangocairo and
# libsystemd and libpipewire. Output goes to $ARPINO_BUILD_DIR (default /tmp/arpino-build).
# Prints the folder with the programs as its last line.
set -euo pipefail
configuration=${1:-debug}
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
command -v swift > /dev/null || { echo "swift is not on PATH" >&2; exit 1; }
pkg-config --exists wayland-client xkbcommon atspi-2 Qt6Widgets Qt6DBus pangocairo libsystemd libpipewire-0.3 ||
    { echo "development files missing: wayland, xkbcommon, at-spi2-core, qt6-base, pango, pipewire or systemd" >&2; exit 1; }
export ARPINO_LINUX_NATIVE=1
arguments=(-c "$configuration" --scratch-path "${ARPINO_BUILD_DIR:-/tmp/arpino-build}/native")
# The installed program must run on a machine without Swift.
[ "$configuration" = release ] && arguments+=(--static-swift-stdlib)
for product in arpino arpino-settings arpino-selftest; do
    # The filtered warning is SwiftPM's about flags in Pango's pkg-config file.
    nice -n 10 swift build "${arguments[@]}" --product "$product" 2>&1 | sed '/prohibited flag(s)/d' >&2
done
folder=$(swift build "${arguments[@]}" --show-bin-path)
cp platforms/linux/Sources/ArpinoLinux/Resources/config-v1.linux.default.json "$folder/"
echo "$folder"
