#!/bin/bash
# install.sh [folder]   builds Arpino and installs it for this user only:
#   ~/.local/share/arpino             the program, Settings and the default profile
#   ~/.local/bin/arpino               a link to it
#   the application menu entry "Arpino" with its icon
# With a folder it installs what build.sh put there instead of building.
# It starts nothing and changes nothing outside the home folder. A file or
# link that is already there and is not exactly what an earlier install made
# stops it before anything is changed. What it makes is written down in
# ~/.local/share/arpino/installed-files, for uninstall.sh.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
. "$here/installed-files.sh"

# Exec arguments are quoted, then backslashes are escaped for the desktop
# entry string. The same literal path is checked by LinuxLoginItem.
desktop_exec() {
    local character encoded='' path=$1 i
    [[ $path != *'='* && $path != *[[:cntrl:]]* ]] ||
        fail "A desktop launcher path cannot contain = or control characters."
    for ((i=0; i<${#path}; i++)); do
        character=${path:i:1}
        case $character in
            '\') encoded+='\\\\' ;;
            '"'|'$'|'`') encoded+='\\'"$character" ;;
            '%') encoded+='%%' ;;
            *) encoded+="$character" ;;
        esac
    done
    printf '"%s"' "$encoded"
}
# Some menu and login parsers test the executable before expanding %% or
# decoding quoted backslashes. Prefer the installed link for these paths.
launcher_path=$program/arpino
case $launcher_path in
    *'='*|*'%'*|*'\'*|*'"'*|*'$'*|*'`'*) launcher_path=$bin/arpino ;;
esac
launcher=$(desktop_exec "$launcher_path")

check() {
    # Do not let an old listener start a newly installed Settings helper or
    # reload its configuration while the packaged profile is being replaced.
    is_running && fail "Arpino is running. Quit it from its tray icon first."
    if there "$program"; then
        [ -d "$program" ] && [ ! -L "$program" ] || fail "$program is not a folder. Nothing was installed."
        if there "$list"; then
            is_our_list || fail "$list is not a list that this installer made, or was changed since. Nothing was installed."
        else
            [ -z "$(ls -A -- "$program")" ] || fail "$program holds files that this installer did not make. Nothing was installed."
        fi
    fi
    local target
    for target in "${targets[@]}" "$old_default"; do
        ! there "$target" || is_unchanged "$target" ||
            fail "$target exists and is not from this installer, or was changed since. Nothing was installed."
    done
}
check
built=${1:-}
if [ -z "$built" ]; then
    built=$("$here/build.sh" release | tail -1)
    check  # building takes a while
fi
[ -f "$built/arpino" ] && [ -f "$built/arpino-settings" ] || fail "Arpino or its Settings window is missing in $built."

# Everything is made ready aside first.
stage=$(mktemp -d)
trap 'rm -r -- "${stage:?}"' EXIT
strip -o "$stage/0" "$built/arpino"
cat "$built/config-v1.linux.default.json" > "$stage/1"
ln -s "$program/arpino" "$stage/2"
cat > "$stage/3" <<ENTRY
[Desktop Entry]
Type=Application
Name=Arpino
Comment=Use the mouse pointer from the keyboard
Exec=$launcher
Icon=$id
Terminal=false
StartupNotify=false
Categories=Utility;Accessibility;
Keywords=mouse;pointer;keyboard;grid;
ENTRY
for i in "${!sizes[@]}"; do cat "$(icon_file "${sizes[i]}" "$root")" > "$stage/$((4 + i))"; done
chmod 644 "$stage"/[13456789]*
settings_index=$((4 + ${#sizes[@]}))
strip -o "$stage/$settings_index" "$built/arpino-settings"
chmod 755 "$stage/0" "$stage/$settings_index"

# Folders, from the outside in; the new ones are written down.
made=()
folder_for() {
    [ -d "$1" ] && return
    folder_for "$(dirname -- "$1")"
    mkdir -- "$1"
    if holds_ours "$1"; then made+=("$1"); fi
}
# The list is always replaced whole.
write_list() {
    local new
    new=$(mktemp -- "$program/.arpino-XXXXXXXX")
    cat > "$new"
    mv -T -- "$new" "$list"
}
folder_for "$program"
umask 077
there "$list" || echo "$header" | write_list
for target in "${targets[@]}"; do folder_for "$(dirname -- "$target")"; done
{
    for folder in "${made[@]}"; do printf 'dir\t-\t%s\n' "$folder"; done
    for i in "${!targets[@]}"; do printf '%s\t%s\n' "$(describe "$stage/$i")" "${targets[i]}"; done
} > "$stage/list"
# Old and new lines side by side first: if this is cut short, each file is
# still known, whichever version it is.
cat "$list" "$stage/list" > "$stage/both"
write_list < "$stage/both"

for i in "${!targets[@]}"; do
    target=${targets[i]}
    new=$(mktemp -u -- "$(dirname -- "$target")/.arpino-XXXXXXXX")
    # A new name, then swapped in. This follows no link.
    if [ -L "$stage/$i" ]; then ln -s -- "$(readlink "$stage/$i")" "$new"
    else (set -C; cat "$stage/$i" > "$new"); chmod --reference="$stage/$i" -- "$new"; fi
    there "$target" && ! is_unchanged "$target" && { rm -- "${new:?}"; fail "$target was changed just now. Run this again."; }
    mv -T -- "$new" "$target"
done
# Retire only the old packaged default named and hashed by the old list.
# User settings are stored elsewhere and are never part of an install.
if there "$old_default"; then
    is_unchanged "$old_default" || fail "$old_default was changed just now. Run this again."
    rm -- "$old_default"
fi
{ echo "$header"; grep -P '^dir\t' "$list"; grep -vP '^dir\t' "$stage/list"; } | awk '!seen[$0]++' > "$stage/final"
write_list < "$stage/final"

"$program/arpino" --version
echo "Installed. Start it from the application menu, or run: arpino"
