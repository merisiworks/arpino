#!/bin/bash
# Offline release preparation. Never uploads, installs or changes device rights.
#   scripts/linux/release-arch.sh prepare DESTINATION
#   scripts/linux/release-arch.sh sign DESTINATION
# Desktop and device tests belong in a disposable KDE session between the steps.
set -euo pipefail
umask 022
unset CDPATH
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fail() { echo "Arpino release: $*" >&2; exit 1; }
[[ $# == 2 && ( $1 == prepare || $1 == sign ) ]] || fail 'Use prepare or sign and an output directory.'
dest=$(realpath -m -- "$2")
cd "$here/../.."
[[ $(uname -sm) == 'Linux x86_64' && $EUID != 0 ]] || fail 'Use an unprivileged Arch x86_64 build account.'
[[ -d Sources/ArpinoCore && ! -d platforms/macos/Merisi ]] || fail 'Use the public Arpino checkout.'
[[ -z $(git status --porcelain) ]] || fail 'Start with a clean, committed source tree.'
revision=$(git rev-parse HEAD)
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
export SOURCE_DATE_EPOCH
temp=$(mktemp -d)
trap 'rm -rf -- "${temp:?}"' EXIT
keydir=$PWD/platforms/linux/arch
fp=$(<"$keydir/fingerprint")
[[ $fp =~ ^[A-F0-9]{40}$ ]] || fail 'Invalid release key fingerprint.'

if [[ $1 == prepare ]]; then
    [[ ! -e $dest && ! -L $dest ]] || fail 'Choose a new output directory.'
    mkdir -p "$temp/source"
    git archive "$revision" | tar -xf - -C "$temp/source"
    cd "$temp/source"
    export ARPINO_BUILD_DIR=$temp/build
    scripts/linux/test.sh portable > "$temp/tests.log" 2>&1 || { tail -30 "$temp/tests.log" >&2; exit 1; }
    grep '^✔ Test run with ' "$temp/tests.log"
    [[ $(grep -c '^✔ Test run with [1-9][0-9]* tests .*passed' "$temp/tests.log") == 2 ]] ||
        fail 'Both portable test targets must report passing.'
    built=$(scripts/linux/build.sh release | tail -1)
    archive=$(scripts/linux/package.sh "$built" "$temp/files")
    unset LD_LIBRARY_PATH
    package=$(scripts/linux/package-arch.sh "$archive" "$temp/files")
    scripts/linux/package-check.sh "$archive"
    scripts/linux/package-arch-check.sh "$package" "$archive"
    scripts/linux/check-release.py "$archive" "$package"
    install -m644 "$keydir/arpino-linux-release.asc" "$temp/files/"
    mkdir -p "$(dirname "$dest")"
    mkdir -m700 "$dest"
    mkdir "$dest/candidate" "$dest/test"
    cd "$temp/files"
    # Publish the two packages, public key and checksum list, plus three signatures.
    sha256sum "$(basename "$package")" "$(basename "$archive")" arpino-linux-release.asc > SHA256SUMS
    cp -- ./*.zst ./*.zst.sha256 SHA256SUMS arpino-linux-release.asc "$dest/candidate/"
    tar --zstd -xf "$archive" --strip-components=2 -C "$dest/test" "$(basename "$archive" .tar.zst)/build"
    for file in arpino arpino-settings config-v1.linux.default.json; do
        test -s "$dest/test/$file" || fail 'Incomplete release test directory.'
    done
    strip -o "$dest/test/arpino-selftest" "$built/arpino-selftest"
    chmod 755 "$dest/test/arpino-selftest"
    cp "$temp/tests.log" "$dest/test/"
    printf '%s\n' "$revision" > "$dest/revision"
    sha256sum SHA256SUMS > "$dest/manifest.sha256"
    echo "Ready for the isolated desktop checks in $dest/test"
    exit 0
fi

[[ $(<"$dest/revision") == "$revision" ]] || fail 'The candidate was built from another revision.'
[[ ! -e $dest/signed && ! -L $dest/signed ]] || fail 'There is already a signed release here.'
unset LD_LIBRARY_PATH
cd "$dest/candidate"
sha256sum --check --strict "$dest/manifest.sha256"
sha256sum --check --strict SHA256SUMS
cmp arpino-linux-release.asc "$keydir/arpino-linux-release.asc"
archives=(arpino-*-linux-x86_64.tar.zst)
packages=(arpino-*-x86_64.pkg.tar.zst)
[[ ${#archives[@]} == 1 && ${#packages[@]} == 1 ]] || fail 'Expected one bundle and one package.'
archive=${archives[0]}
package=${packages[0]}
sha256sum "$package" "$archive" arpino-linux-release.asc | cmp - SHA256SUMS
"$here/check-release.py" "$archive" "$package"
"$here/package-arch-check.sh" "$package" "$archive"

stage=$(mktemp -d "$dest/.sign-XXXXXXXX")
trap 'rm -rf -- "${temp:?}" "${stage:?}"' EXIT
mkdir "$stage/downloads"
cp -- "$package" "$archive" SHA256SUMS arpino-linux-release.asc "$stage/downloads/"
cd "$stage/downloads"
sha256sum --check --strict "$dest/manifest.sha256"
sha256sum "$package" "$archive" arpino-linux-release.asc | cmp - SHA256SUMS
for file in "$archive" "$package" SHA256SUMS; do
    # Normal interactive use is via pinentry. A protected file descriptor can
    # instead be provided by a secret manager on an unattended signing host.
    if [[ -n ${ARPINO_PASSPHRASE_FILE:-} ]]; then
        gpg --no-options --batch --pinentry-mode loopback --passphrase-fd 3 \
            --local-user "$fp" --detach-sign "$file" 3<"$ARPINO_PASSPHRASE_FILE"
    else
        gpg --no-options --local-user "$fp" --detach-sign "$file"
    fi
    "$here/verify-arch.sh" "$file"
done
sha256sum --strict -c SHA256SUMS
chmod 644 ./*
# Rebuild the AUR package without the signing home, a network or an agent.
unset GNUPGHOME ARPINO_PASSPHRASE_FILE
sha256sum "$archive" > "$archive.sha256"
aur_package=$("$here/package-arch.sh" --aur "$archive" "$temp/aur")
"$here/package-arch-check.sh" "$aur_package" "$archive"
rm -- "$archive.sha256"
mv "$temp/aur/aur" "$stage/aur"
cd "$dest"
mv -T "$stage" signed
echo "Verified downloads and AUR files in $dest/signed. Nothing has been published."
