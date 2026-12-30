#!/bin/bash
# Compiles Arpino and puts Arpino.app together, without a signature.
# build-app.sh and release.sh use this script.
#
#   scripts/bundle.sh FOLDER APP_ID [debug]
#
# FOLDER must exist. It gets Arpino.app and Arpino.dSYM. With the second one,
# you can read a crash report.
set -euo pipefail
unset CDPATH

out="$(cd "$1" && pwd)"
app_id="$2"
configuration="${3:-release}"
app="$out/Arpino.app"
binary="$app/Contents/MacOS/Arpino"
resources="$app/Contents/Resources"
cd "$(dirname "$0")/.."

xcrun swift build -c "$configuration" --product Arpino
compiled="$(xcrun swift build -c "$configuration" --product Arpino --show-bin-path)/Arpino"

# Somebody can have opened the app of the last build while this one ran. It would
# go on without its files.
if lsof -a -c Arpino -d txt -t -- "$binary" >/dev/null 2>&1; then
  echo "error: the Arpino in $out is open. Choose Quit Arpino in its menu, and then try again." >&2
  exit 1
fi

rm -rf "$app" "$out/Arpino.dSYM"
mkdir -p "$app/Contents/MacOS" "$resources"
cp "$compiled" "$binary"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $app_id" "$app/Contents/Info.plist"
# The smallest picture has 64 pixels. macOS puts a gray frame around smaller ones.
iconutil --convert icns --output "$resources/AppIcon.icns" Resources/AppIcon.iconset
cp Resources/MenuBarIcon*.png LICENSE THIRD_PARTY_LICENSES.md "$resources/"

# The symbols name the folder of the build, so they do not stay in the app.
xcrun dsymutil "$binary" -o "$out/Arpino.dSYM"
xcrun strip -Sx "$binary"
