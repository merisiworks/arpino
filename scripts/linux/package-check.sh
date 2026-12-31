#!/bin/bash
# package-check.sh <archive made by package.sh> [trusted earlier bundle]
# Uses only a disposable home. Never starts the keyboard listener.
set -euo pipefail
archive=$(realpath "${1:?which archive?}")
older=${2:-}
work=$(mktemp -d)
trap 'rm -rf -- "${work:?}"' EXIT
mkdir -m 700 "$work"/{home,run,"unpacked bundle"}
test_home=$work/home
run() { env -i HOME="$test_home" PATH="/usr/bin:/bin" XDG_RUNTIME_DIR="$work/run" "$@"; }
installed=$test_home/.local/share/arpino
settings=$test_home/.config/arpino
mkdir -p "$settings"
printf 'false\n' > "$settings/pointer-actions.json"
(cd "$(dirname "$archive")" && sha256sum --strict --quiet -c "$(basename "$archive").sha256")
tar --zstd -xf "$archive" -C "$work/unpacked bundle"
bundle="$work/unpacked bundle/$(basename "$archive" .tar.zst)"
(cd "$bundle" && sha256sum --strict --quiet -c SHA256SUMS)
[ ! -e "$bundle/build/config-v1.windows.default.json" ]
[ ! -e "$bundle/build/arpino-selftest" ]
grep -q 'wlr-layer-shell-unstable-v1.xml' "$bundle/WAYLAND_NOTICES.txt"
grep -q 'Dracula' "$bundle/THIRD_PARTY_LICENSES.md"
for app in arpino arpino-settings; do
    deps=$(run ldd "$bundle/build/$app")
    ! grep -Eq 'not found|lib(swift|Foundation|dispatch|BlocksRuntime)' <<< "$deps" || exit 1
done
grep -q 'libpipewire-0.3.so' <<< "$(run ldd "$bundle/build/arpino")"
echo "PASS   Archive, checksums and dependencies without the Swift toolchain"
if [ -n "$older" ]; then
    older=$(realpath "$older")
    (cd "$older" && sha256sum --strict --quiet -c SHA256SUMS)
    run "$older/scripts/linux/install.sh" "$older/build" > /dev/null
    [ -f "$installed/config-v1.windows.default.json" ] || [ -f "$installed/config-v1.linux.default.json" ]
    prior=$(run "$test_home/.local/bin/arpino" --version)
fi
sed 's/"lineStep": 3/"lineStep": 4/' "$bundle/build/config-v1.linux.default.json" > "$settings/config.json"
cp "$settings/config.json" "$work/expected.json"
run "$bundle/install.sh" > /dev/null
[ "$(run "$test_home/.local/bin/arpino" --version)" = "$(run "$bundle/build/arpino" --version)" ]
[ -x "$installed/arpino-settings" ] && [ ! -e "$installed/arpino-selftest" ] || exit 1
[ ! -e "$installed/config-v1.windows.default.json" ]
cmp "$bundle/build/config-v1.linux.default.json" "$installed/config-v1.linux.default.json"
run "$test_home/.local/bin/arpino" check
cmp "$work/expected.json" "$settings/config.json"
"$(dirname "$0")/profile-check.py" "$installed/arpino"
echo "PASS   Installer and packaged profile from a folder with spaces"
printf 'changed\n' >> "$bundle/build/config-v1.linux.default.json"
if run "$bundle/install.sh" >"$work/log" 2>&1; then echo "Installed damaged bundle" >&2; exit 1; fi
grep -q 'FAILED' "$work/log"
run "$bundle/uninstall.sh" > /dev/null
[ ! -e "$installed" ] && [ ! -L "$test_home/.local/bin/arpino" ] || exit 1
[ "$(cat "$settings/pointer-actions.json")" = false ]
cmp "$work/expected.json" "$settings/config.json"
echo "PASS   Changed payload refused and uninstall preserved user preferences"
if [ -n "$older" ]; then
    run "$older/scripts/linux/install.sh" "$older/build" > /dev/null
    [ "$prior" = "$(run "$test_home/.local/bin/arpino" --version)" ]
    run "$older/scripts/linux/uninstall.sh" > /dev/null
    echo "PASS   Upgrade from $prior and rollback to the original bundle"
fi
