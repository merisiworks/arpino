#!/bin/bash
# Verify a release file with the public Arpino Linux key only.
# Usage: scripts/linux/verify-arch.sh FILE [FILE.sig]
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
keydir=$here/../../platforms/linux/arch
fingerprint=$(<"$keydir/fingerprint")
[[ $fingerprint =~ ^[A-F0-9]{40}$ ]] || exit 1
file=$(realpath -e -- "${1:?Which release file?}")
signature=$(realpath -e -- "${2:-$file.sig}")
[[ -f $file && -s $file && -f $signature && -s $signature ]] || exit 1

# A private, empty keyring avoids importing release keys into anyone's
# personal or system trust database. Never retrieve keys from the network.
keys=$(mktemp -d)
trap 'rm -rf -- "${keys:?}"' EXIT
gpg --no-options --batch --no-autostart --homedir "$keys" --quiet \
    --import "$keydir/arpino-linux-release.asc"
gpg --no-options --batch --no-autostart --homedir "$keys" --no-auto-key-retrieve \
    --assert-signer "$fingerprint" --verify "$signature" "$file"
printf 'Verified %s with the Arpino Linux key %s\n' "$(basename "$file")" "$fingerprint"
