#!/bin/bash
# install-check.sh <folder of build.sh>   tests install.sh and uninstall.sh in
# throw-away home folders. Prints one JSON object per check.
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
built=$(cd "${1:?which build?}" && pwd) || exit 1
work=$(mktemp -d) || exit 1
trap 'rm -r -- "${work:?}"' EXIT
id=works.merisi.arpino
failures=0

fresh() {
    home=$(mktemp -d "$work/home-XXXXXX") || exit 1
    share=$home/.local/share
    mkdir -m700 "$home/run" || exit 1
}
run() { env -i PATH="$PATH" HOME="$home" XDG_RUNTIME_DIR="$home/run" "$here/$1.sh" "${@:2}" > "$home/run/output" 2>&1; }
# A missing tool, a signal or a usage error cannot count as a refusal.
refused() {
    local code=0
    run "$@" || code=$?
    [[ $code == 1 ]]
}
# Every file, link and folder with its content, to compare before and after.
picture() { (cd "$home" && find . -path ./run -prune -o -printf '%y %p %l ' \( -type f -exec sha256sum {} \; -o -printf '\n' \)); }
# Keep the build folder a single argument, also on the negative path.
both_refuse_unchanged() {
    local snapshot
    snapshot=$(picture) || return 1
    refused install "$built" && [[ $(picture) == "$snapshot" ]] &&
        refused uninstall && [[ $(picture) == "$snapshot" ]]
}
result() {
    local outcome=passed
    [ "$2" = 0 ] || { outcome=FAILED; failures=$((failures + 1)); }
    printf '{"check":"%s","result":"%s","detail":"%s"}\n' "$1" "$outcome" "$(tail -2 "$home/run/output" | tr '\n"' " '" | sed "s|$home|~|g")"
}

fresh; before=$(picture)
run install "$built" && "$home/.local/bin/arpino" --version > /dev/null &&
    [ "$(stat -c %a "$share/arpino/arpino")" = 755 ] && [ -x "$share/arpino/arpino-settings" ] && [ -s "$share/icons/hicolor/512x512/apps/$id.png" ]
result "install into an empty home" $?
run install "$built" && [ "$(grep -c '^file' "$share/arpino/installed-files")" = 9 ]
result "install again over it" $?
run uninstall && [ "$(picture)" = "$before" ]
result "uninstall leaves the home as it was" $?
refused uninstall
result "uninstall when nothing is installed" $?

# Recreate the earlier installer's manifest and protected Windows-profile
# resource. A locally changed copy must stop the upgrade before any write.
fresh
run install "$built"
current=$share/arpino/config-v1.linux.default.json
old=$share/arpino/config-v1.windows.default.json
rm -- "$share/arpino/arpino-settings"
sed -i '\|/arpino/arpino-settings$|d' "$share/arpino/installed-files"
mv -- "$current" "$old"
sed -i 's/config-v1\.linux\.default/config-v1.windows.default/' "$share/arpino/installed-files"
mkdir -p "$home/.config/arpino"
echo 'personal settings' > "$home/.config/arpino/config.json"
echo 'changed' >> "$old"
before=$(picture)
refused install "$built" && [ "$(picture)" = "$before" ]
result "a changed old default stops the upgrade" $?
cp -- "$built/config-v1.linux.default.json" "$old"
run install "$built" && [ ! -e "$old" ] && cmp -s "$current" "$built/config-v1.linux.default.json" &&
    run uninstall && [ ! -e "$share/arpino" ] && [ "$(cat "$home/.config/arpino/config.json")" = 'personal settings' ]
result "upgrade replaces just the tracked default and keeps the user's settings" $?

# Nothing that is there already is overwritten, followed or removed.
for place in ".local/bin/arpino" ".local/share/applications/$id.desktop" ".local/share/arpino/arpino" ".local/share/arpino/arpino-settings" \
    ".local/share/icons/hicolor/128x128/apps/$id.png"; do
    for kind in file link; do
        fresh; mkdir -p "$(dirname "$home/$place")"; echo mine > "$home/precious"
        [ $kind = file ] && echo mine > "$home/$place" || ln -s "$home/precious" "$home/$place"
        before=$(picture)
        refused install "$built" && [ "$(picture)" = "$before" ]
        result "a $kind of someone else at $place stops the install" $?
    done
done
fresh; mkdir -p "$share" "$home/elsewhere"; ln -s "$home/elsewhere" "$share/arpino"; before=$(picture)
refused install "$built" && [ "$(picture)" = "$before" ]
result "a link in place of the program folder stops the install" $?

fresh; run install "$built"
echo mine > "$home/precious"
echo changed >> "$share/applications/$id.desktop"
rm "$home/.local/bin/arpino"; ln -s "$home/precious" "$home/.local/bin/arpino"
mkdir -p "$share/icons/hicolor/96x96/apps"; echo mine > "$share/icons/hicolor/96x96/apps/$id.png"
echo mine > "$share/arpino/notes"
before=$(picture); refused install "$built" && [ "$(picture)" = "$before" ]
result "changed files stop a new install" $?
run uninstall && [ ! -e "$share/arpino/arpino" ] && grep -q changed "$share/applications/$id.desktop" &&
    [ "$(readlink "$home/.local/bin/arpino")" = "$home/precious" ] && [ "$(cat "$home/precious")" = mine ] &&
    [ -e "$share/icons/hicolor/96x96/apps/$id.png" ] && [ -e "$share/arpino/notes" ] &&
    [ ! -e "$share/icons/hicolor/128x128" ] && [ "$(grep -c 'Left alone' "$home/run/output")" = 2 ]
result "uninstall keeps changed, replaced and never installed files" $?

fresh; run install "$built"; echo mine > "$home/precious"
printf 'file\t%s\t%s\n' "$(sha256sum < "$home/precious" | cut -d' ' -f1)" "$home/precious" >> "$share/arpino/installed-files"
before=$(picture); refused uninstall && [ "$(picture)" = "$before" ]
result "a line added to the list stops the uninstall" $?

fresh; run install "$built"; other=$share/icons/hicolor/96x96/apps/$id.png
mkdir -p "$(dirname "$other")"; echo mine > "$other"
printf 'file\t%s\t%s\n' "$(sha256sum < "$other" | cut -d' ' -f1)" "$other" >> "$share/arpino/installed-files"
both_refuse_unchanged
result "an icon size that Arpino does not install stops both scripts" $?

# A list that this installer did not write is somebody else's.
fresh; run install "$built"; cp "$share/arpino/installed-files" "$home/run/good"
hash=$(printf 0%.0s {1..64})
bad=("personal notes" "" "works.merisi.arpino installed files, version 2, made by install.sh")
for line in "file\t$hash\t$home/precious" "file\tnothing\t$share/arpino/arpino" "dir\t-\t$home" "dir\t-\t/tmp" \
    "link\t/bin/sh\t$home/.local/bin/arpino" "file\t$hash" "file\t$hash\t$share/arpino/arpino\tmore" \
    "file\t$hash\t$share/arpino/../../../precious" "run\tthis\tnow" \
    "file\t$hash\t$share/icons/hicolor/96x96/apps/$id.png" "file\t$hash\t$share/icons/hicolor/016x16/apps/$id.png" \
    "file\t$hash\t$share/icons/hicolor/128x64/apps/$id.png" "file\t$hash\t$home/.local/bin/arpino" \
    "link\t$share/arpino/arpino\t$share/arpino/arpino" "link\t$share/arpino/arpino\t$share/applications/$id.desktop" \
    "dir\t-\t$share/icons/hicolor/96x96" "dir\t-\t$share/icons/hicolor/128x128/apps/$id.png" "dir\t-\t$share/arpino/notes"; do
    bad+=("$(head -1 "$home/run/good")"$'\n'"$(printf '%b' "$line")")
done
wrong=0
for text in "${bad[@]}"; do
    if [ -n "$text" ]; then printf '%s\n' "$text"; fi > "$share/arpino/installed-files"
    both_refuse_unchanged || wrong=$((wrong + 1))
done
head -c -20 "$home/run/good" > "$share/arpino/installed-files"
both_refuse_unchanged || wrong=$((wrong + 1))
result "${#bad[@]} foreign or damaged lists and a cut one stop both scripts" "$wrong"
cat "$home/run/good" > "$share/arpino/installed-files"
run uninstall && [ ! -e "$share/arpino" ]
result "the right list works again" $?

fresh; run install "$built"; touch "$home/run/arpino.lock"
exec 9< "$home/run/arpino.lock"; flock -n 9
before=$(picture); refused install "$built" && [ "$(picture)" = "$before" ]
result "upgrade while Arpino runs" $?
refused uninstall && [ -e "$share/arpino/arpino" ]
result "uninstall while Arpino runs" $?
exec 9<&-
exit $((failures > 0))
