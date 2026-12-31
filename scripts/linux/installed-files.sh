# shellcheck shell=bash
# Shared by install.sh and uninstall.sh: where the files go, and the list of
# what was put there. Its first line says who made it and in which version.
# Each other line is: kind, value, path, with tabs between them. Kinds: "file"
# with its SHA-256, "link" with its target, "dir" for a folder that the
# installer made.
: "${HOME:?}"
data=${XDG_DATA_HOME:-$HOME/.local/share}
program=$data/arpino
bin=$HOME/.local/bin
id=works.merisi.arpino
list=$program/installed-files
header="works.merisi.arpino installed files, version 1, made by install.sh"
sizes=(16 32 128 256 512)

# The archive contains only the five launcher sizes. A source build reuses
# the public app artwork plus the small icons for the KDE menu.
icon_file() {
    local root=$2 name=icon_${1}x${1}.png
    if [ -d "$root/Icons" ]; then
        printf '%s\n' "$root/Icons/$name"
    elif [ -f "$root/platforms/linux/Icons/$name" ]; then
        printf '%s\n' "$root/platforms/linux/Icons/$name"
    else
        printf '%s\n' "$root/Resources/AppIcon.iconset/$name"
    fi
}

old_default=$program/config-v1.windows.default.json
targets=("$program/arpino" "$program/config-v1.linux.default.json" "$bin/arpino" "$data/applications/$id.desktop")
for size in "${sizes[@]}"; do targets+=("$data/icons/hicolor/${size}x$size/apps/$id.png"); done
targets+=("$program/arpino-settings")

fail() { echo "$1" >&2; exit 1; }
case $HOME$data in
    *$'\n'* | *$'\t'*) fail "The home folder has a line break or tab in its name." ;;
esac
[[ $HOME = /* && $data = /* ]] || fail "HOME and XDG_DATA_HOME must be full paths."

there() { [ -e "$1" ] || [ -L "$1" ]; }

# What is at a path now, as the kind and value of a list line.
describe() {
    if [ -L "$1" ]; then printf 'link\t%s' "$(readlink -- "$1")"
    elif [ -f "$1" ]; then
        local sum
        sum=$(sha256sum < "$1") && printf 'file\t%s' "${sum%% *}"
    else printf 'other\t-'
    fi
}

# True when the list has this path, just as it is now.
is_unchanged() {
    [ -f "$list" ] && [ ! -L "$list" ] || return 1
    grep -qxF -- "$(describe "$1")"$'\t'"$1" "$list"
}

# The one list of what this version makes: "file" or "link" for a place that is
# one of its targets. Nothing else is ever written to or removed, whatever the
# list on disk says.
kind_of() {
    local target
    # Version 1 of the original Linux installer recorded this exact file.
    if [ "$1" = "$old_default" ]; then echo file; return 0; fi
    for target in "${targets[@]}"; do
        [ "$1" = "$target" ] || continue
        if [ "$1" = "$bin/arpino" ]; then echo link; else echo file; fi
        return 0
    done
    return 1
}

# A folder that one of the installed files is in, however far out, but never
# the home folder itself or anything outside it and the data folder.
holds_ours() {
    local target
    case $1 in "$HOME"/* | "$data" | "$data"/*) ;; *) return 1 ;; esac
    for target in "${targets[@]}"; do [[ $target = "$1"/* ]] && return 0; done
    return 1
}

# True when the whole list is one that install.sh of this version writes.
# Asked before anything is changed: another file of this name is not touched,
# nor is anything it names.
is_our_list() {
    [ -f "$list" ] && [ ! -L "$list" ] && [ -z "$(tail -c 1 -- "$list")" ] || return 1
    local first=1 line kind value path rest
    while IFS= read -r line; do
        if [ $first = 1 ]; then [ "$line" = "$header" ] || return 1; first=0; continue; fi
        IFS=$'\t' read -r kind value path rest <<< "$line"
        [ -z "$rest" ] || return 1
        case $kind in
            file) [[ $value =~ ^[0-9a-f]{64}$ ]] && [ "$(kind_of "$path")" = file ] || return 1 ;;
            link) [ "$value" = "$program/arpino" ] && [ "$(kind_of "$path")" = link ] || return 1 ;;
            dir) [ "$value" = - ] && holds_ours "$path" || return 1 ;;
            *) return 1 ;;
        esac
    done < "$list"
    [ $first = 0 ]
}

is_running() {
    pgrep -u "$(id -u)" -x arpino > /dev/null && return 0
    local lock=${XDG_RUNTIME_DIR:-/nonexistent}/arpino.lock
    [ -f "$lock" ] && [ ! -L "$lock" ] && ! flock -n "$lock" true
}
