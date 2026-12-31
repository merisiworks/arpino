#!/bin/bash
# overlay-pictures.sh <arpino-selftest> <output-folder>
# Pictures of the grid as a KWin really shows it. The KWin is a second,
# invisible one with its own bus and settings; the desktop is not touched.
set -euo pipefail
selftest=$(realpath "$1"); mkdir -p "$2"; out=$(realpath "$2")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
read -ra screenshot_flags <<< "$(pkg-config --cflags --libs cairo libsystemd)"
read -ra pointer_flags <<< "$(pkg-config --cflags --libs libei-1.0 libsystemd)"
read -ra drawing_flags <<< "$(pkg-config --cflags --libs pangocairo)"
gcc -o "$work/screenshot" "$here/screenshot.c" "${screenshot_flags[@]}"
gcc -Wall -Wextra -Werror -o "$work/virtual-click" "$here/virtual-click.c" "${pointer_flags[@]}"
src="$here/../../platforms/linux/Sources/CArpinoLinux"
gcc -Wall -Wextra -Werror -I"$src" -I"$src/include" "$here/selection-check.c" "$src/render.c" "$src/selection.c" \
    "${drawing_flags[@]}" -lm -o "$work/selection-check"
"$work/selection-check"
gcc -Wall -Wextra -Werror -I"$src" -I"$src/include" "$here/expansion-check.c" "$src/expansion.c" \
    "$src/render.c" "$src/selection.c" "${drawing_flags[@]}" -lm -o "$work/expansion-check"
"$work/expansion-check"
"$selftest" --save-overlay "$work/commands"
cat > "$work/inside.sh" <<'INSIDE'
#!/bin/bash
set -eo pipefail
# --scale of kwin_wayland only enlarges the screen; the scale is set from here.
# This bus and this socket belong to the nested KWin alone.
case "$WAYLAND_DISPLAY" in arpino-nested-*) ;; *) echo "not the nested KWin"; exit 1;; esac
QT_QPA_PLATFORM=wayland timeout 10 kscreen-doctor output.1.scale.1.45 2>&1 | tail -3
sleep 0.5
coproc SHOW { "$SELFTEST" --show-overlay "$WORK/commands"; }
show_pid=$SHOW_PID
for picture in grid row-chosen cell-chosen free-mode drag-ready drag-held free-pending free-drag after-hiding; do
    read -r line <&"${SHOW[0]}"; echo "$line"
    if [[ $picture != after-hiding ]]; then
        [[ $line == *"\"$picture\""* && $line == *'"result":"shown"'* ]] || exit 1
    fi
    sleep 0.4
    "$WORK/screenshot" "$OUT/$picture.png"
    if [[ $picture == drag-held ]]; then
        timeout 13 "$HERE/drag-check.py" "$WORK/virtual-click" "$WORK/commands/drag.txt" "$WORK/screenshot" "$OUT"
    fi
    echo >&"${SHOW[1]}"
done
wait "$show_pid"
coproc OPENING { timeout 25 "$SELFTEST" --opening-check "$WORK/commands"; }
opening_pid=$OPENING_PID
for picture in current-opening current-settled buckets-opening buckets-settled opening-delayed selection-enter \
               opening-selected selection-pulse selection-settled selection-instant opening-hidden; do
    read -r line <&"${OPENING[0]}"; echo "$line"
    [[ $line == *"\"$picture\""* && $line == *'"result":"shown"'* ]] || exit 1
    sleep 0.08
    "$WORK/screenshot" "$OUT/$picture.png"
    echo >&"${OPENING[1]}"
done
wait "$opening_pid"
for style in current buckets; do
    if cmp -s "$OUT/$style-opening.png" "$OUT/grid.png"; then echo "Missing $style effect"; exit 1; fi
    cmp "$OUT/$style-settled.png" "$OUT/grid.png"
done
cmp "$OUT/opening-delayed.png" "$OUT/grid.png"
cmp "$OUT/opening-selected.png" "$OUT/row-chosen.png"
if cmp -s "$OUT/selection-enter.png" "$OUT/row-chosen.png"; then echo "Missing row fade"; exit 1; fi
if cmp -s "$OUT/selection-pulse.png" "$OUT/cell-chosen.png"; then echo "Missing cell pulse"; exit 1; fi
if cmp -s "$OUT/selection-instant.png" "$OUT/row-chosen.png"; then echo "Missing resting glow"; exit 1; fi
cmp "$OUT/selection-settled.png" "$OUT/cell-chosen.png"
"$WORK/selection-check" "$OUT/current-opening.png" "$OUT/buckets-opening.png" \
                        "$OUT/selection-enter.png" "$OUT/row-chosen.png"
cmp "$OUT/opening-hidden.png" "$OUT/after-hiding.png"
echo "PASS   Both openings, delayed callback, row fade, cell pulse, instant selection and hide"
INSIDE
chmod +x "$work/inside.sh"
export WORK=$work OUT=$out SELFTEST=$selftest HERE=$here
"$here/nested-kwin.sh" "$work/inside.sh"
