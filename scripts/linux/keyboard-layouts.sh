#!/bin/bash
# Each group of layouts goes to a separate private KWin and Wayland seat.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
selftest=${1:?Usage: keyboard-layouts.sh path-to-arpino-selftest}
check_keymaps() {
    XKB_DEFAULT_LAYOUT="$1" XKB_DEFAULT_VARIANT="${2:-}" XKB_DEFAULT_OPTIONS='' \
        "$here/nested-kwin.sh" "$selftest" --layout-check
}
check_keymaps es,it,pt,br
check_keymaps gb,dk,fo,is
check_keymaps se,no,fi,ch
check_keymaps be,cz,tr,hu
check_keymaps jp,kr,cn,nl
check_keymaps us,us,us,us dvorak,colemak,intl,workman
check_keymaps fr,ca,de,us bepo,fr,neo,dvp
check_keymaps ru,de,fr,gr
