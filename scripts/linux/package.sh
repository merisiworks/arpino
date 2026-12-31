#!/bin/bash
# package.sh [release-folder [output-directory]]
# Produces a self-contained per-user installer for the current architecture.
set -euo pipefail
umask 022
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
built=${1:-}
if [ -z "$built" ]; then built=$("$here/build.sh" release | tail -1); fi
built=$(cd "$built" && pwd)
out=${2:-$root/artifacts}
mkdir -p -- "$out"
out=$(cd "$out" && pwd)
fail() { echo "Cannot package Arpino. $1" >&2; exit 1; }
[ "$(uname -s)" = Linux ] || fail "Build on Linux."
export LC_ALL=C
unset LD_LIBRARY_PATH
version=$("$built/arpino" --version)
[[ $version =~ ^Arpino\ ([0-9]+\.[0-9]+\.[0-9]+-linux)$ ]] || fail "Unexpected version."
name="arpino-${BASH_REMATCH[1]}-$(uname -m)"
archive=$name.tar.zst
for target in "$archive" "$archive.sha256"; do
    [ ! -e "$out/$target" ] && [ ! -L "$out/$target" ] || fail "$out/$target already exists."
done
work=$(mktemp -d "$out/.package-XXXXXXXX")
trap 'rm -rf -- "${work:?}"' EXIT
stage="$work/$name"
mkdir -p "$stage"/{build,scripts/linux}
for app in arpino arpino-settings; do
    deps=$(ldd "$built/$app") || fail "Cannot check dependencies of $app."
    if grep -Eq 'not found|lib(swift|Foundation|dispatch|BlocksRuntime)|=> (/(tmp|home)/|\./)' <<< "$deps"; then
        fail "$app requires a missing library or the build environment. Use build.sh release."
    fi
    strip -o "$stage/build/$app" "$built/$app"
    chmod 755 "$stage/build/$app"
done
profile=config-v1.linux.default.json
cmp -s "$built/$profile" "$root/platforms/linux/Sources/ArpinoLinux/Resources/$profile" ||
    fail "The packaged Linux default is missing or out of date."
install -m644 "$built/$profile" "$stage/build/"
install -m755 "$here"/{install,uninstall}.sh "$stage/scripts/linux/"
install -m644 "$here/installed-files.sh" "$stage/scripts/linux/"
# Use precisely the installer's sizes, even if the source tree contains more.
(
    . "$here/installed-files.sh"
    mkdir "$stage/Icons"
    for size in "${sizes[@]}"; do
        install -m644 "$(icon_file "$size" "$root")" "$stage/Icons/"
    done
)
core=$root
install -m644 "$root/LICENSE" "$core/THIRD_PARTY_LICENSES.md" "$root/platforms/linux/README.md" "$stage/"
protocols=$root/platforms/linux/Protocols
(
    cat "$protocols/COPYING.wayland-protocols"
    for xml in "$protocols"/*.xml; do
        grep -q '<copyright>' "$xml" && grep -q '</copyright>' "$xml" || fail "Missing license in $xml."
        printf '\n%s\n\n' "$(basename "$xml")"
        sed -n '/<copyright>/,/<\/copyright>/{ /<copyright>/d; /<\/copyright>/d; p; }' "$xml"
    done
) > "$stage/WAYLAND_NOTICES.txt"
license=${ARPINO_SWIFT_LICENSE:-}
if [ -z "$license" ] && command -v swiftc >/dev/null; then
    license="$(dirname "$(readlink -f "$(command -v swiftc)")")/../share/swift/LICENSE.txt"
fi
[ -s "$license" ] || fail "Point ARPINO_SWIFT_LICENSE at the toolchain's share/swift/LICENSE.txt."
install -m644 "$license" "$stage/SWIFT_LICENSE.txt"
cat > "$stage/install.sh" <<'INSTALL'
#!/bin/bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
sha256sum --strict --quiet -c SHA256SUMS
exec scripts/linux/install.sh "$PWD/build"
INSTALL
cat > "$stage/uninstall.sh" <<'UNINSTALL'
#!/bin/bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
exec scripts/linux/uninstall.sh
UNINSTALL
chmod 755 "$stage"/{install,uninstall}.sh
chmod 644 "$stage/WAYLAND_NOTICES.txt"
find "$stage" -type d -exec chmod 755 {} +
(
    cd "$stage"
    find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
    sha256sum --strict --quiet -c SHA256SUMS
)
(
    cd "$work"
    tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - "$name" |
        zstd -q -T2 -8 > "$archive"
    sha256sum "$archive" > "$archive.sha256"
    chmod 644 "$archive" "$archive.sha256"
    # Publish complete files. Another invocation cannot clobber a build.
    ln "$archive" "$out/$archive"
    ln "$archive.sha256" "$out/$archive.sha256"
)
printf '%s\n' "$out/$archive"
