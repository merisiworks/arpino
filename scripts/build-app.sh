#!/bin/bash
# Builds Arpino.app from this checkout and signs it for this Mac.
#
#   scripts/build-app.sh                    build into build/Arpino.app
#   scripts/build-app.sh --install          also copy it to ~/Applications
#   scripts/build-app.sh --sign "NAME"      sign with this certificate. The name
#                                           can also be its SHA-1 fingerprint.
#   scripts/build-app.sh --debug            a build that logs each pointer step.
#                                           CONTRIBUTING.md shows how to read it.
#
# macOS connects the permission to the signature. Sign each build with the same
# certificate, or you must give Arpino the permission again after each one.
# INSTALL.md explains the choices.
set -euo pipefail
unset CDPATH

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Arpino.app"
INSTALLED="$HOME/Applications/Arpino.app"
BUNDLE_ID="works.merisi.arpino.dev"

usage() {
  sed -n '2,9s/^# \{0,1\}//p' "$0"
}

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

say() {
  printf '%s\n' "$1"
}

install=no
wanted=""
configuration=release
while [ "$#" -gt 0 ]; do
  case "$1" in
    --install) install=yes ;;
    --debug) configuration=debug ;;
    --sign)
      [ "$#" -ge 2 ] && [ -n "$2" ] || fail '--sign needs the name of a certificate.'
      wanted="$2"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown option %s\n\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

# ------------------------------------------------------ before a long build

[ "$(uname -s)" = Darwin ] || fail "Arpino builds only on macOS."
[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] \
  || fail "Arpino needs a Mac with Apple silicon."
needed="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$ROOT/Resources/Info.plist")"
needs="the build needs Apple's command line tools, version $needed or later."
tools="$(xcode-select -p 2>/dev/null)" \
  || fail "$needs This Mac has none. To install them, run: xcode-select --install"
# For example, nobody has accepted the license of a new Xcode yet.
sdk="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null)" \
  || fail "$needs The tools in $tools do not work:
$(xcrun --sdk macosx --show-sdk-version 2>&1 || true)"
if ! printf '%s\n' "$needed" "$sdk" | sort -VC; then
  if [ "$tools" = /Library/Developer/CommandLineTools ]; then
    advice="To update them, open System Settings > General > Software Update."
  else
    advice="Update Xcode. Or use the command line tools without it. To install them, run: xcode-select --install
Then put DEVELOPER_DIR=/Library/Developer/CommandLineTools before the command for the build."
  fi
  fail "$needs This Mac uses version $sdk, in $tools.
$advice"
fi

bundle_id_of() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

# Finds a running copy by its file, whatever path has started it.
is_open() {
  lsof -a -c Arpino -d txt -t -- "$1/Contents/MacOS/Arpino" >/dev/null 2>&1
}

# Says why the app at this path must stay, or nothing if a new one may take its
# place.
reason_to_keep() {
  if [ -L "$1" ]; then
    echo "$INSTALLED is a link. Remove it, and then try again."
  elif [ ! -e "$1" ]; then
    return
  elif [ "$(bundle_id_of "$1")" != "$BUNDLE_ID" ]; then
    echo "$INSTALLED is not a build from source. Move it to another folder, and then try again."
  elif is_open "$1"; then
    echo "Arpino is open. Choose Quit Arpino in its menu, and then try again."
  fi
}

# Before the build, and again right before the new app takes its place.
check_installed() {
  local reason
  reason="$(reason_to_keep "$INSTALLED")"
  [ -z "$reason" ] || fail "$reason"
}
[ "$install" = no ] || check_installed
# The build replaces this one. If it stayed open, macOS would only bring it to the
# front when somebody opens the new one.
! is_open "$APP" || fail "the Arpino in $BUILD is open. Choose Quit Arpino in its menu, and then try again."

# Each line: the fingerprint, a space, and the name of a certificate.
certificates() {
  security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "\(.*\)"$/\1 \2/p' | sort -u
}

# Prints each certificate whose name or fingerprint is exactly this.
certificates_named() {
  certificates | NAME="$1" awk '
    substr($0, 42) == ENVIRON["NAME"] || substr($0, 1, 40) == ENVIRON["NAME"]'
}

# The certificate of the installed copy: its fingerprint, and then its name.
installed_certificate() {
  local folder
  folder="$(mktemp -d)"
  codesign -d --extract-certificates="$folder/" "$INSTALLED" 2>/dev/null || true
  # The first file is the certificate that signed. The others signed that one.
  [ ! -f "$folder/0" ] || shasum -a 1 "$folder/0" | cut -c 1-40 | tr a-f A-F
  rm -rf "$folder"
  codesign -dvv "$INSTALLED" 2>&1 | sed -n 's/^Authority=//p' | sed -n 1p
}

chosen=""
if [ "$wanted" = - ]; then
  : # An ad hoc signature, by request.
elif [ -n "$wanted" ]; then
  chosen="$(certificates_named "$wanted")"
  if [ "$(wc -l <<<"$chosen")" -gt 1 ]; then
    fail "more than one valid certificate has this name. Use the fingerprint of one of them:
$chosen"
  fi
  if [ -z "$chosen" ]; then
    names="$(certificates | cut -d ' ' -f 2- | sort -u | sed 's/^/  /')"
    fail "there is no valid certificate with the name \"$wanted\". These are valid:
${names:-  (none)}"
  fi
else
  # The same certificate as before keeps the permission valid. A renewed one from
  # Apple has another fingerprint and the same name, and that is enough.
  if [ -d "$INSTALLED" ]; then
    while [ -z "$chosen" ] && read -r previous; do
      chosen="$(certificates_named "$previous" | sed -n 1p)"
    done < <(installed_certificate)
  fi
  if [ -z "$chosen" ]; then
    chosen="$(certificates | grep ' Apple Development: ' | sort -k 2 | sed -n 1p || true)"
  fi
fi

# ----------------------------------------------------------------- the build

say "Building Arpino. The first build takes about a minute."
mkdir -p "$BUILD"
log="$BUILD/build.log"
if ! "$ROOT/scripts/bundle.sh" "$BUILD" "$BUNDLE_ID" "$configuration" >"$log" 2>&1; then
  grep -E 'error:' "$log" | sort -u | sed -n 1,20p >&2 || true
  fail "the build failed. The full log is in $log"
fi

signer="${chosen%% *}"
codesign --force --options runtime --timestamp=none --sign "${signer:--}" "$APP" 2>>"$log" \
  || fail "codesign could not sign the app. The full log is in $log"
codesign --verify --strict "$APP" || fail "the signature of the new app is not valid."

if [ -n "$chosen" ]; then
  say "Signed with: ${chosen#* }"
else
  say "Signed ad hoc, without a certificate. After each such build, you must give the permission again:"
  say "see INSTALL.md."
fi

# --------------------------------------------------------------- the install

if [ "$install" = no ]; then
  say "Ready: $APP"
  exit 0
fi

# Exchanges the installed app with the one in the folder for this installation.
# One of the two can be missing. This is one step, so there is a complete app at
# every moment. (mv would put an app into a folder that has its name.)
exchange() {
  xcrun swift - "$staged/Arpino.app" "$INSTALLED" <<'END'
import Darwin
let (first, second) = (CommandLine.arguments[1], CommandLine.arguments[2])
let (hasFirst, hasSecond) = (access(first, F_OK) == 0, access(second, F_OK) == 0)
let (from, to) = hasFirst ? (first, second) : (second, first)
if renamex_np(from, to, UInt32(hasFirst && hasSecond ? RENAME_SWAP : RENAME_EXCL)) != 0 {
    perror(second)
    exit(1)
}
END
}

is_complete() {
  codesign --verify --strict "$1" && cmp -s "$APP/Contents/MacOS/Arpino" "$1/Contents/MacOS/Arpino"
}

# A folder keeps this number when it is moved. The stat of GNU has other options,
# and it can come first in the PATH.
number_of() {
  /usr/bin/stat -f '%d:%i' "$1" 2>/dev/null || true
}

# Another program can put something else in the place of the app at any moment. So
# this script deletes only the app that it knows by its number.
clean_up() {
  if [ ! -e "$staged/Arpino.app" ] || [ "$(number_of "$staged/Arpino.app")" = "$may_go" ]; then
    rm -rf "$staged"
  else
    printf 'error: what was in %s is now in %s\n' "$INSTALLED" "$staged" >&2
  fi
}

mkdir -p "$HOME/Applications"
# One installation at a time. The folder stays locked until this script ends.
exec 9<"$HOME/Applications"
lockf -s -t 60 9 || fail "another installation is still running. Wait until it has ended, and then try again."

staged="$(mktemp -d "$HOME/Applications/.arpino-install.XXXXXX")"
may_go=""
trap clean_up EXIT
mkdir "$staged/Arpino.app"
new="$(number_of "$staged/Arpino.app")"
may_go="$new"
ditto "$APP" "$staged/Arpino.app"
is_complete "$staged/Arpino.app" || fail "the copy of the new app is not complete."
check_installed

# From here on, Control-C does nothing until each app is in its place.
trap '' INT TERM HUP
exchange || fail "the new app could not go to $INSTALLED"
[ "$(number_of "$INSTALLED")" = "$new" ] || fail "another program has just changed $INSTALLED"

# The old app is deleted only after a last look at both. It goes back if someone
# has started it, or has put another app there, in the meantime.
if is_complete "$INSTALLED"; then
  reason="$(reason_to_keep "$staged/Arpino.app")"
else
  reason="the new app in $INSTALLED is not complete."
fi
if [ -n "$reason" ]; then
  exchange || true
  fail "$reason"
fi
may_go="$(number_of "$staged/Arpino.app")"
say "Installed: $INSTALLED"
say "To start it: open \"$INSTALLED\""
