# Release Arpino

For Arch Linux, follow [the separate Linux release process](releasing-linux.md). The instructions below apply to macOS.

This page is for maintainers. To build the app for yourself, see [Install Arpino](../INSTALL.md).

[`scripts/release.sh`](../scripts/release.sh) makes a release: it runs the tests, builds the app, signs it, lets Apple notarize it, and makes a zip file and a draft on GitHub. The draft is not public until you publish it.

## Set up one time

You need a membership in the Apple Developer Program.

1. In Xcode, open **Settings → Accounts → Manage Certificates** and add a **Developer ID Application** certificate.
2. Make an app-specific password for your Apple Account. Then save it in your keychain. Apple's tool asks for the password, so the script never sees it.

   ```sh
   xcrun notarytool store-credentials arpino-notary --apple-id YOUR_APPLE_ID --team-id TEAM_ID
   ```

3. Sign in to GitHub with `gh auth login`.

## Make a release

1. Increase `CFBundleShortVersionString` and `CFBundleVersion` in [`Resources/Info.plist`](../Resources/Info.plist).
2. In [CHANGELOG.md](../CHANGELOG.md), give the changes a section with the new version.
3. Merge these changes into `main` and get that commit.
4. Try everything that needs no account. This also shows if the app builds from a fresh clone.

   ```sh
   scripts/release.sh --dry-run
   ```

5. Make the release.

   ```sh
   scripts/release.sh
   ```

6. Download the zip file of the draft on a Mac that has never had Arpino. Install it, give the permission, and try each mode with real keys. No script can do this.
7. Publish the draft. Then GitHub makes the tag, for example `v1.0.0`.
8. Make sure that the tag has the commit that the script built. At its end, the script prints the commit and the command for this.

If a step fails, correct the cause and start the script again. It keeps nothing of a try that failed, so every release gets all the checks. A failed upload can leave a draft on GitHub. Delete it first.

There is one exception. If the script says that everything is done, but the files could not go to their folder, the draft is complete. Do not start again. Move the files yourself, from the folder that the script names.

After publication, run `scripts/prepare-cask` in the [Homebrew tap](https://github.com/merisiworks/homebrew-tap) with the local release ZIP. Review and publish the updated cask.

## What you get

The files are in `build/release/Arpino-VERSION`:

| File | Contents |
| --- | --- |
| `Arpino-VERSION.zip` | The app. Its ticket from Apple is attached, so the first launch also works offline. |
| `SHA256SUMS` | The checksum of the zip file |
| `Arpino-VERSION.dSYM.zip` | The symbols. You need them to read a crash report. Keep this file, and do not publish it. |
| `notes.md` | The text of the release, from the changelog |

A release has the app ID `works.merisi.arpino`. A build from source has `works.merisi.arpino.dev`, so macOS keeps its permission separate from that of a release.

## What the script makes sure of

It builds a fresh clone of the current commit, so no other file of your checkout gets into the app. It stops if:

- your checkout has changes, or the commit is not in `main` on GitHub
- the changelog has no section for the version, or GitHub has a tag or a release for it already
- a test target did not say that all its tests passed
- Apple does not accept the app
- the app in the zip file has the wrong ID, version, build number, minimum version of macOS, signature or team
- that app has an entitlement, no hardened runtime, or the path of your home folder
- the symbols are not those of that app
- GitHub does not have exactly the zip file that the script checked, and its checksum
