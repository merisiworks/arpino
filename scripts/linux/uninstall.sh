#!/bin/bash
# uninstall.sh   removes what install.sh put in place, by its own list, and
# only what is still exactly as it was installed. Your settings in
# ~/.config/arpino stay.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$here/installed-files.sh"
[ -d "$program" ] && [ ! -L "$program" ] && [ -f "$list" ] && [ ! -L "$list" ] ||
    fail "Arpino was not installed by install.sh, so nothing was removed."
is_our_list || fail "$list is not a list that install.sh made, or was changed since, so nothing was removed."
is_running && fail "Arpino is running. Quit it from its tray icon first."

kept=0
folders=()
declare -A seen=()
while IFS=$'\t' read -r kind value path; do
    if [ "$kind" = dir ]; then folders+=("$path"); continue; fi
    [ -z "${seen[$path]:-}" ] || continue
    seen[$path]=1
    there "$path" || continue
    if is_unchanged "$path"; then rm -- "${path:?}"
    else echo "Left alone, it was changed or replaced: $path"; kept=1; fi
done < <(tail -n +2 -- "$list")
rm -- "${list:?}"
# Folders the installer made, from the inside out, if nothing else is in them.
for ((i = ${#folders[@]} - 1; i >= 0; i--)); do
    [ -L "${folders[i]}" ] || rmdir -- "${folders[i]}" 2> /dev/null || true
done
[ "$kept" = 0 ] && echo "Arpino is removed." || echo "Arpino is removed, except for what is named above."
echo "Settings were left in ${XDG_CONFIG_HOME:-$HOME/.config}/arpino, if there are any."
