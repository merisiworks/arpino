#!/bin/bash
# Regenerates the checked-in Wayland client code from the vendored protocol
# files. Needs wayland-scanner. Only for changing or updating a protocol.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../platforms/linux"
out=Sources/CArpinoLinux/protocol
for xml in Protocols/*.xml; do
    name=$(basename "$xml" .xml)
    wayland-scanner client-header "$xml" "$out/$name-client-protocol.h"
    wayland-scanner private-code "$xml" "$out/$name-protocol.c"
    # Normalize whitespace emitted in blank comment lines and at EOF.
    sed -i -e 's/[[:blank:]]*$//' -e '${/^$/d;}' "$out/$name-client-protocol.h" "$out/$name-protocol.c"
done
