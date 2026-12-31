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
gpg --no-options --batch --homedir "$keys" --dearmor \
    < "$keydir/arpino-linux-release.asc" > "$keys/release.gpg"
# Reject expired and revoked signatures too. A zero GnuPG exit code alone
# does not require GOODSIG, and signing subkeys have their own fingerprints.
if ! gpg --no-options --batch --no-autostart --homedir "$keys" --no-auto-key-retrieve \
        --no-default-keyring --keyring "$keys/release.gpg" --status-fd 1 \
        --assert-signer "$fingerprint" --verify "$signature" "$file" > "$keys/status" 2> "$keys/log" ||
    ! awk -v fp="$fingerprint" '
        $2 == "NEWSIG" { n++ }
        $2 == "GOODSIG" { good++ }
        $2 == "VALIDSIG" && $NF == fp { valid++ }
        END { exit !(n == 1 && good == 1 && valid == 1) }
    ' "$keys/status"; then
    cat "$keys/log" >&2
    echo 'Expected one valid signature from the current Arpino Linux signing key.' >&2
    exit 1
fi
printf 'Verified %s with the Arpino Linux key %s\n' "$(basename "$file")" "$fingerprint"
