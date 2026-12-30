#!/bin/bash
# Makes a release of Arpino: tests, build, signature, notarization, a zip file
# and a draft on GitHub.
#
#   scripts/release.sh --dry-run    the same with an ad hoc signature, without
#                                   Apple and GitHub. It needs no account.
#   scripts/release.sh              the release
#
# It builds a fresh clone of the current commit, so no other file of your
# checkout gets into the app. The draft is not public until you publish it, and
# only then GitHub makes the tag. docs/releasing.md explains the setup.
set -euo pipefail
unset CDPATH

BUNDLE_ID="works.merisi.arpino"
REPOSITORY="merisiworks/arpino"
NOTARY_PROFILE="${NOTARY_PROFILE:-arpino-notary}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

step() {
  printf '\n== %s\n' "$1"
}

case "$#:${1:-}" in
  0:) dry_run=no ;;
  1:--dry-run) dry_run=yes ;;
  *)
    sed -n '2,11s/^# \{0,1\}//p' "$0" >&2
    exit 2
    ;;
esac

# ------------------------------------------------ before anything takes long

info() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$2/Info.plist"
}

# GitHub must have the commit in main. It must not have this version: a tag that
# is there already counts more than the commit of the draft.
check_github() {
  local url="https://github.com/$REPOSITORY.git" tag releases
  git fetch --quiet "$url" main
  git merge-base --is-ancestor "$commit" FETCH_HEAD || fail "this commit is not in main on GitHub."
  tag="$(git ls-remote "$url" "refs/tags/v$version")"
  [ -z "$tag" ] || fail "GitHub has the tag v$version already."
  releases="$(gh release list --repo "$REPOSITORY" --limit 1000 --json tagName --jq '.[].tagName')"
  ! grep -Fxq "v$version" <<<"$releases" || fail "GitHub has v$version already. If it is a draft that a
failed try has left, delete it: https://github.com/$REPOSITORY/releases"
}

cd "$ROOT"
changes="$(git status --porcelain)"
[ -z "$changes" ] || fail "commit or remove your changes first."
commit="$(git rev-parse HEAD)"
version="$(info CFBundleShortVersionString Resources)"
notes="$(awk -v version="$version" '
  /^## / { here = ($2 == version); next }
  here' CHANGELOG.md)"
[ -n "$notes" ] || fail "CHANGELOG.md has no section for version $version."

if [ "$dry_run" = yes ]; then
  identity="-"
  team=""
  timestamp="--timestamp=none"
  name="Arpino-$version-dry-run"
else
  identity="$(security find-identity -v -p codesigning \
    | sed -n 's/^.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)"
  [ -n "$identity" ] || fail "there is no Developer ID Application certificate in your keychain."
  [ "$(printf '%s\n' "$identity" | wc -l)" -eq 1 ] \
    || fail "there is more than one Developer ID Application certificate in your keychain."
  team="$(printf '%s' "$identity" | sed 's/.*(\(.*\))$/\1/')"
  timestamp="--timestamp"
  name="Arpino-$version"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null \
    || fail "notarytool cannot use the profile $NOTARY_PROFILE."
  check_github
fi

# This folder stays empty until the end, and then gets all files in one step. After
# an error, it is gone again, and you can start the script once more.
out="$ROOT/build/release/$name"
work=""
result=""
mkdir -p "$ROOT/build/release"
mkdir "$out" 2>/dev/null || fail "$out exists already. Move it, and then try again."
trap 'rm -rf "$work" "$result"; rmdir "$out" 2>/dev/null || true' EXIT
work="$(mktemp -d /private/tmp/arpino-release.XXXXXX)"
result="$(mktemp -d "$out.XXXXXX")"

step "Arpino $version, commit $commit"
git clone --quiet "$ROOT" "$work/source"
git -C "$work/source" checkout --quiet --detach "$commit"

step "Tests"
"$work/source/scripts/test.sh"

step "Build and signature"
if ! "$work/source/scripts/bundle.sh" "$work" "$BUNDLE_ID" >"$work/build.log" 2>&1; then
  tail -n 40 "$work/build.log" >&2
  fail "the build failed."
fi
app="$work/Arpino.app"
codesign --force --options runtime "$timestamp" --sign "$identity" "$app"

if [ "$dry_run" = no ]; then
  step "Notarization"
  ditto -c -k --keepParent "$app" "$work/notary.zip"
  xcrun notarytool submit "$work/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait \
    | tee "$work/notary.txt" || true
  if ! grep -q 'status: Accepted' "$work/notary.txt"; then
    id="$(sed -n 's/^ *id: //p' "$work/notary.txt" | sed -n 1p)"
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true
    fail "Apple did not accept the app. The reasons are above."
  fi
  xcrun stapler staple "$app"
fi

# ------------------------------------- the checks, on the app from the zip file

step "Checks"
ditto -c -k --keepParent "$app" "$result/$name.zip"
# From here on, the script knows the file by this number.
digest="$(shasum -a 256 "$result/$name.zip" | cut -d ' ' -f 1)"
mkdir "$work/unzipped"
ditto -x -k "$result/$name.zip" "$work/unzipped"
app="$work/unzipped/Arpino.app"
binary="$app/Contents/MacOS/Arpino"

[ "$(info CFBundleIdentifier "$app/Contents")" = "$BUNDLE_ID" ] || fail "the app ID is wrong."
[ "$(info CFBundleShortVersionString "$app/Contents")" = "$version" ] || fail "the version is wrong."
[ "$(info CFBundleVersion "$app/Contents")" = "$(info CFBundleVersion Resources)" ] \
  || fail "the build number is wrong."
[ "$(lipo -archs "$binary")" = arm64 ] || fail "the app is not for Apple silicon only."
minimum="$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" { print $2 }')"
[ "$(info LSMinimumSystemVersion "$app/Contents")" = "$minimum" ] \
  || fail "the program is built for macOS $minimum, but Info.plist has another version."
uuid_of() {
  xcrun dwarfdump --uuid "$1" | awk '{ print $2 }'
}
[ "$(uuid_of "$binary")" = "$(uuid_of "$work/Arpino.dSYM")" ] || fail "the symbols are not those of this app."
# grep ends with 1 if it finds nothing, and with 2 if it cannot search.
found=0
grep -aFq -- "$HOME" "$binary" || found=$?
[ "$found" = 1 ] || fail "the app contains the path of your home folder."

codesign --verify --strict "$app"
signature="$(codesign -d --verbose=2 "$app" 2>&1)"
grep -q 'flags=.*runtime' <<<"$signature" || fail "the app has no hardened runtime."
entitlements="$(codesign -d --entitlements - --xml "$app" 2>/dev/null)"
! grep -q '<key>' <<<"$entitlements" || fail "the app has entitlements."
if [ "$dry_run" = no ]; then
  grep -q "^TeamIdentifier=$team$" <<<"$signature" || fail "another team signed the app."
  xcrun stapler validate "$app"
  assessment="$(spctl --assess --type execute --verbose=2 "$app" 2>&1)" || fail "$assessment"
  grep -q 'source=Notarized Developer ID' <<<"$assessment" || fail "$assessment"
fi
printf 'All checks passed.\n'

# ------------------------------------------------------------------ the result

sums="$digest  $name.zip"
printf '%s\n' "$sums" >"$result/SHA256SUMS"
printf '%s\n' "$notes" >"$result/notes.md"
# With this you can read a crash report. Keep it, and do not publish it.
ditto -c -k --keepParent "$work/Arpino.dSYM" "$result/$name.dSYM.zip"

if [ "$dry_run" = no ]; then
  step "Draft on GitHub"
  check_github
  # GitHub must have these two files and no other one.
  expected="$(printf 'SHA256SUMS sha256:%s\n%s.zip sha256:%s' \
    "$(printf '%s\n' "$sums" | shasum -a 256 | cut -d ' ' -f 1)" "$name" "$digest" | sort)"
  # gh takes a name with [ or * for a pattern, and what comes after # for a label. So it
  # gets these names without the path of this folder.
  (cd "$result" && gh release create "v$version" --repo "$REPOSITORY" --draft --target "$commit" \
    --title "Arpino $version" --notes-file notes.md "$name.zip" SHA256SUMS) \
    && uploaded="$(gh release view "v$version" --repo "$REPOSITORY" --json assets \
      --jq '.assets[] | .name + " " + .digest' | sort)" \
    && [ "$uploaded" = "$expected" ] \
    || fail "GitHub does not have the files that this script has checked. Delete the draft, if there
is one, and then start this script again: https://github.com/$REPOSITORY/releases"
fi
# mv would put the folder into the empty one, and not in its place.
if ! python3 -c 'import os, sys; os.rename(*sys.argv[1:])' "$result" "$out"; then
  trap 'rm -rf "$work"' EXIT
  fail "everything is done, but the files could not go to $out
They are in $result"
fi

if [ "$dry_run" = yes ]; then
  step "The dry run passed: $out"
  exit 0
fi
cat <<END

Next:
1. Try the zip file of the draft on a Mac that has never had Arpino.
2. Publish the draft. GitHub makes the tag v$version.
3. Make sure that the tag has the commit $commit:
   git ls-remote https://github.com/$REPOSITORY.git v$version
END
