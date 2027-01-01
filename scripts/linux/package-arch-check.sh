#!/bin/bash
# package-arch-check.sh <Arch package> <matching Linux bundle>
# Exercise pacman itself inside a throwaway user namespace, with no host
# package database, home, devices, session bus or network.
set -euo pipefail
package=$(realpath -e -- "${1:?which Arch package?}")
archive=$(realpath -e -- "${2:?which Linux archive?}")
verify() {
    local sum
    sum=$(sha256sum < "$1")
    [[ -f $1.sha256 && $(<"$1.sha256") == "${sum%% *}  $(basename "$1")" ]]
}
verify "$package" && verify "$archive" || { echo 'Package or bundle checksum mismatch.' >&2; exit 1; }
metadata=$(bsdtar -xOf "$package" .PKGINFO)
pkg=$(sed -n 's/^pkgname = //p' <<< "$metadata")
[[ $pkg == arpino || $pkg == arpino-bin ]]
grep -qx 'packager = Merisi Works' <<< "$metadata"
for requirement in 'glibc>=2.44' 'qt6-base>=6.12' 'kwin>=6.8'; do
    grep -Fxq "depend = $requirement" <<< "$metadata"
done
grep -qx 'arch = x86_64' <<< "$metadata"
grep -qx 'depend = libpipewire' <<< "$metadata"
mapfile -t dependencies < <(sed -n 's/^depend = //p' <<< "$metadata")
(( ${#dependencies[@]} > 0 ))
pacman -T -- "${dependencies[@]}"
echo 'PASS   Package metadata, checksums and host dependencies'
bundle=$(basename "$archive" .tar.zst)
[[ $bundle =~ ^arpino-([0-9]+\.[0-9]+\.[0-9]+-linux)-x86_64$ ]]
version=${BASH_REMATCH[1]}
recipe=$(dirname "${BASH_SOURCE[0]}")/../../platforms/linux/arch/PKGBUILD.in
revision=$(sed -n 's/^pkgrel=//p' "$recipe")
[[ $revision =~ ^[1-9][0-9]*$ ]]
grep -Fqx "pkgver = ${version%-linux}-$revision" <<< "$metadata"
[[ $(basename "$package") == "$pkg-${version%-linux}-$revision-x86_64.pkg.tar.zst" ]]
env -i PATH=/usr/bin:/bin LC_ALL=C bwrap --unshare-all --die-with-parent --new-session \
    --uid 0 --gid 0 --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib /lib64 \
    --dev /dev --proc /proc --tmpfs /tmp --tmpfs /target --dir /etc --dir /root --setenv HOME /root \
    --ro-bind "$package" /arpino.pkg.tar.zst --ro-bind "$archive" /release.tar.zst --chdir /tmp \
    bash -eu -o pipefail -s -- "$bundle" "$version" "$pkg" <<'INSIDE'
[[ $(id -u) == 0 && ! -d /var/lib/pacman && ! -d /dev/input ]]
mkdir -p /target/var/lib/pacman /target/var/cache/pacman/pkg /target/var/log /root/.config/arpino
printf '[options]\nArchitecture = auto\nLocalFileSigLevel = Optional\n' > /etc/pacman.conf
echo false > /root/.config/arpino/pointer-actions.json
pactest() {
    pacman --config /etc/pacman.conf --root /target --dbpath /target/var/lib/pacman \
        --cachedir /target/var/cache/pacman/pkg --logfile /target/var/log/pacman.log --noconfirm "$@"
}
# Runtime dependencies were checked on the host. The private database
# contains only this one package and is never connected to a repository.
pactest -Udd --noscriptlet /arpino.pkg.tar.zst >install.log || { cat install.log; exit 1; }
pactest -Qkk "$3"
test "$(readlink -f /target/usr/bin/arpino)" = /target/usr/lib/arpino/arpino
test "$(/target/usr/bin/arpino --version)" = "Arpino $2"
test -x /target/usr/lib/arpino/arpino-settings
for file in LICENSE SWIFT_LICENSE.txt THIRD_PARTY_LICENSES.md WAYLAND_NOTICES.txt; do
    bsdtar -xOf /release.tar.zst "$1/$file" | cmp - "/target/usr/share/licenses/$3/$file"
done
bsdtar -xOf /release.tar.zst "$1/README.md" | cmp - /target/usr/share/doc/arpino/README.md
/target/usr/bin/arpino defaults > /tmp/defaults.json
/target/usr/bin/arpino check /tmp/defaults.json
# Check each path separately. An earlier failure in an && list can pass
# under set -e, and -e alone misses dangling links.
for path in /target/usr/lib/arpino/arpino-selftest /target/etc /target/usr/lib/{systemd,udev}; do
    test ! -e "$path"
    test ! -L "$path"
done
desktop=/target/usr/share/applications/works.merisi.arpino.desktop
desktop-file-validate "$desktop"
grep -qx 'Exec=/usr/bin/arpino' "$desktop"
for size in 16 32 128 256 512; do
    bsdtar -xOf /release.tar.zst "$1/Icons/icon_${size}x${size}.png" |
        cmp - "/target/usr/share/icons/hicolor/${size}x$size/apps/works.merisi.arpino.png"
done
echo 'PASS   Isolated pacman install, executable, Settings, desktop entry and icons'
for file in arpino arpino-settings config-v1.linux.default.json; do
    bsdtar -xOf /release.tar.zst "$1/build/$file" | cmp - "/target/usr/lib/arpino/$file"
done
echo 'PASS   Installed binaries and profile match the verified per-user bundle byte for byte'
pactest -R --noscriptlet "$3" >remove.log || { cat remove.log; exit 1; }
test ! -e /target/usr/bin/arpino
test ! -L /target/usr/bin/arpino
test ! -e /target/usr/lib/arpino
test ! -e "$desktop"
test ! -d /target/usr || test -z "$(find /target/usr ! -type d -print -quit)"
test "$(cat /root/.config/arpino/pointer-actions.json)" = false
echo 'PASS   Isolated pacman removal leaves the user configuration in place'
INSIDE
