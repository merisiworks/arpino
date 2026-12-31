#!/bin/bash
# package-arch.sh [--aur] <trusted archive from package.sh> [output directory]
# A local Arch package built from exactly the files in the per-user release.
# Never downloads dependencies, installs a package or grants device access.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
recipe=$here/../../platforms/linux/arch
pkg=arpino
if [[ ${1:-} == --aur ]]; then pkg=arpino-bin; shift; fi
archive=$(realpath -e -- "${1:?which checked Linux archive?}")
name=$(basename "$archive")
out=${2:-$(dirname "$archive")}
fail() { echo "Cannot package for Arch. $1" >&2; exit 1; }
[[ $(uname -m) == x86_64 && $name =~ ^arpino-([0-9]+\.[0-9]+\.[0-9]+)-linux-x86_64\.tar\.zst$ ]] ||
    fail 'Expected the x86_64 Linux release archive.'
version=${BASH_REMATCH[1]}
digest=$(sha256sum < "$archive")
digest=${digest%% *}
[[ -f "$archive.sha256" && $(<"$archive.sha256") == "$digest  $name" ]] || fail 'Archive checksum mismatch.'
mkdir -p -- "$out"
out=$(cd "$out" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "${work:?}"' EXIT
mkdir -m 700 "$work"/{build,local,keys}
extra=()
if [[ $pkg == arpino-bin ]]; then
    [[ -s $archive.sig ]] || fail 'The AUR recipe requires the detached bundle signature.'
    key=$recipe/arpino-linux-release.asc
    fingerprint=$(<"$recipe/fingerprint")
    [[ $fingerprint =~ ^[A-F0-9]{40}$ ]] || fail 'Invalid signing fingerprint.'
    gpg --homedir "$work/keys" --batch --no-options --no-autostart --quiet --import "$key"
    gpg --homedir "$work/keys" --batch --no-options --no-autostart --assert-signer "$fingerprint" \
        --verify "$archive.sig" "$archive" >&2
    extra=(--ro-bind "$archive.sig" "/build/$name.sig" --bind "$work/keys" /home/build/.gnupg)
    cat > "$work/sources" <<'RECIPE'
provides=("arpino=$pkgver")
conflicts=(arpino)
_release="$url/releases/download/linux-v$pkgver"
source=("$_release/$_bundle.tar.zst" "$_release/$_bundle.tar.zst.sig")
RECIPE
    printf "validpgpkeys=('%s')\nsha256sums=('%s' 'SKIP')\n" "$fingerprint" "$digest" >> "$work/sources"
else
    printf '%s\n' 'source=("$_bundle.tar.zst")' "sha256sums=('$digest')" > "$work/sources"
fi
sed -e "s/@NAME@/$pkg/g" -e "s/@VERSION@/$version/g" \
    -e "/^@SOURCES@$/r $work/sources" -e '/^@SOURCES@$/d' "$recipe/PKGBUILD.in" > "$work/build/PKGBUILD"

# makepkg records everything in the visible pacman database in .BUILDINFO.
# Expose only the build tools and the dependency trees of this recipe, never
# the inventory of unrelated applications on the developer's desktop.
export LC_ALL=C
db=/var/lib/pacman/local
cp "$db/ALPM_DB_VERSION" "$work/local/"
(
    # Only the repository's own recipe is sourced, never a bundle script.
    # shellcheck source=../../platforms/linux/arch/PKGBUILD.in
    source "$work/build/PKGBUILD"
    for dep in base-devel "${depends[@]}" "${checkdepends[@]}"; do
        pactree --graph --unique "${dep%%[<>=]*}"
    done
) | awk -F'"' '/ -> / {print $4}' | sort -u > "$work/dependencies"
pacman -Q | awk 'NR == FNR {want[$1] = 1; next} $1 in want {print $1 "-" $2}' "$work/dependencies" - |
    while IFS= read -r entry; do
        mkdir "$work/local/$entry"
        cp "$db/$entry/desc" "$work/local/$entry/"
    done
printf '[options]\nArchitecture = auto\n' > "$work/pacman.conf"
printf 'build:x:%s:%s:Arch build:/home/build:/bin/bash\n' "$(id -u)" "$(id -g)" > "$work/passwd"
cd "$work/build"
build() {
    env -i PATH=/usr/bin:/bin HOME=/home/build LC_ALL=C PKGDEST=/build SRCDEST=/build \
        BUILDDIR=/build PKGEXT=.pkg.tar.zst PACKAGER="Merisi Works" \
        SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(stat -c %Y "$archive")}" \
        bwrap --unshare-all --die-with-parent --new-session --ro-bind /usr /usr \
        --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib /lib64 \
        --dev /dev --proc /proc --tmpfs /tmp --dir /home/build --dir /etc \
        --ro-bind /etc/makepkg.conf /etc/makepkg.conf --ro-bind-try /etc/makepkg.conf.d /etc/makepkg.conf.d \
        --ro-bind "$work/pacman.conf" /etc/pacman.conf --ro-bind "$work/passwd" /etc/passwd \
        --ro-bind "$work/local" /var/lib/pacman/local --bind "$work/build" /build \
        --ro-bind "$archive" "/build/$name" "${extra[@]}" --chdir /build makepkg --nocolor --nosign "$@"
}
listed=$(build --packagelist)
package=$(basename "$listed")
[[ $package == "$pkg-$version-"*"-x86_64.pkg.tar.zst" ]] || fail 'Unexpected package name.'
for file in "$package" "$package.sha256"; do
    [[ ! -e $out/$file && ! -L $out/$file ]] || fail "$out/$file already exists."
done
if [[ $pkg == arpino-bin ]]; then
    [[ ! -e $out/aur && ! -L $out/aur ]] || fail 'AUR output already exists.'
    build --printsrcinfo > .SRCINFO
fi
build --check >&2
sha256sum "$package" > "$package.sha256"
# Stage copies on the destination filesystem before publishing either file.
stage=$(mktemp -d "$out/.arch-package-XXXXXXXX")
trap 'rm -rf -- "${work:?}" "${stage:?}"' EXIT
cp -- "$package" "$package.sha256" "$stage/"
if [[ $pkg == arpino-bin ]]; then
    mkdir "$stage/aur"
    install -m644 PKGBUILD .SRCINFO "$stage/aur/"
    mv -T -- "$stage/aur" "$out/aur"
fi
ln -- "$stage/$package" "$out/$package"
ln -- "$stage/$package.sha256" "$out/$package.sha256"
printf '%s\n' "$out/$package"
