#!/bin/bash
# test.sh             the portable tests, then the self-test
# test.sh portable    only the portable tests (Core, shared logic, Linux logic)
# test.sh native      only the self-test: fake keyboards the desktop cannot see
# test.sh desktop [built [results-parent]]   the isolated KDE, native and install checks
# The check on the real desktop is separate: arpino-selftest --live-desktop
set -euo pipefail
what=${1:-all}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ "$what" = desktop ]; then
    # Even the virtual display tests create short-lived host uinput devices.
    # Check before starting, as well as holding the instance lock in each
    # device-creating test, to avoid interrupting the desktop listener.
    if ( . "$here/installed-files.sh"; is_running ); then
        echo "Quit Arpino before the desktop checks. They create virtual input devices on this machine." >&2
        exit 3
    fi
    folder=${2:-}
    if [ -z "$folder" ]; then folder=$("$here/build.sh" debug | tail -1); fi
    folder=$(cd "$folder" && pwd)
    for app in arpino arpino-settings arpino-selftest; do
        [ -x "$folder/$app" ] || { echo "Missing $folder/$app" >&2; exit 1; }
    done
    parent=${3:-${TMPDIR:-/tmp}}
    mkdir -p -- "$parent"
    results=$(mktemp -d "$parent/arpino-check-XXXXXXXX")
    pictures=$results/images
    mkdir "$pictures"
    printf 'Logs and captures in %s\n' "$results"
    run_check() {
        local name=$1
        shift
        if "$@" > "$results/$name.log" 2>&1; then
            printf 'PASS   %s\n' "$name"
        else
            printf 'FAIL   %s, see %s/%s.log\n' "$name" "$results" "$name" >&2
            tail -15 "$results/$name.log" >&2
            return 1
        fi
    }
    run_check profiles "$here/profile-check.py" "$folder/arpino"
    run_check cursor "$here/cursor-check.py" "$folder/arpino-selftest"
    run_check pause "$here/pause-check.sh" "$folder/arpino-selftest"
    run_check public-pictures "$folder/arpino-selftest" --render-public "$pictures"
    run_check public-surfaces "$here/nested-kwin.sh" "$folder/arpino-selftest" --public-surfaces
    run_check overlay "$here/overlay-pictures.sh" "$folder/arpino-selftest" "$pictures"
    run_check window "$here/window-check.py" "$folder/arpino-selftest" "$pictures"
    run_check layouts "$here/keyboard-layouts.sh" "$folder/arpino-selftest"
    run_check remap env XKB_DEFAULT_LAYOUT=us,de,fr XKB_DEFAULT_VARIANT= XKB_DEFAULT_OPTIONS=grp:lshift_toggle \
        "$here/nested-kwin.sh" "$folder/arpino-selftest" --legend-check
    run_check displays "$here/window-check.py" --displays "$folder/arpino-selftest" "$pictures"
    run_check settings "$here/settings-check.py" "$folder/arpino-settings" "$pictures"
    run_check keyboard "$here/settings-keyboard.sh" "$pictures" "$folder/arpino-selftest"
    run_check welcome "$here/start-check.py" --welcome "$folder/arpino"
    run_check startup "$here/start-check.py" "$folder/arpino"
    run_check native "$folder/arpino-selftest"
    run_check install "$here/install-check.sh" "$folder"
    exit 0
fi
case "$what" in
    all|portable|native) ;;
    *) echo "Usage: $0 [all|portable|native|desktop [built [results-parent]]]" >&2; exit 2 ;;
esac
cd "$here/../.."
if [ "$what" != native ]; then
    env -u ARPINO_LINUX_NATIVE nice -n 10 swift test --no-parallel \
        --scratch-path "${ARPINO_BUILD_DIR:-/tmp/arpino-build}/portable"
fi
if [ "$what" != portable ]; then
    folder=$("$here/build.sh" debug | tail -1)
    "$folder/arpino-selftest"
fi
