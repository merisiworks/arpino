# Releasing Arpino for Arch Linux

The Linux preview has its own version and tag. The [Mac release process](releasing.md), `v` tags, Homebrew cask and default GitHub download are independent.

## Prepare the release

Build in an up-to-date, unprivileged Arch x86_64 account. Start from a clean checkout of the exact public commit you intend to tag. Keep your signing home private and outside the checkout.

1. Review the [build tools and test requirements](../platforms/linux/README.md#from-a-source-checkout). Install the tools for both package formats, Python 3.14+, GnuPG and Git. Only the build needs the Swift 6.4 toolchain.
2. Check the version in `platforms/linux/Sources/ArpinoLinux/main.swift` and the package revision and minimum library versions in [PKGBUILD.in](../platforms/linux/arch/PKGBUILD.in). Update the [guide](../platforms/linux/README.md) and [release notes](../platforms/linux/release-notes.md). For the first preview the tag is `linux-v0.3.0`. Package revision 5 includes the lighter grid, optional desktop accessibility in Getting Started and Settings, and Firefox discovery fixes.
3. Review the diff and commit attribution for personal data. Only the public key and its fingerprint belong in the repository. Compare the fingerprint against the release key through a separate trusted channel.
4. Run the following with Swift on `PATH`. The destination must be new.

```bash
out="$HOME/arpino-arch-0.3.0"
scripts/linux/release-arch.sh prepare "$out"
```

The script exports the committed tree, runs the shared and Linux tests, builds the native release and creates both packages. It checks installation and removal under a disposable home and pacman root, compares their payloads and inspects metadata, library requirements and embedded paths. It leaves the unsigned inputs in `candidate/` and the matching test programs in `test/`. The separate self-test and test logs stay private.

## Test the candidate

Run `scripts/linux/firefox-check.py "$out/test"` and `scripts/linux/firefox-check.py "$out/test" --guide` with and without `--kiosk` to test Settings and Getting Started in an isolated Firefox. Run `scripts/linux/test.sh desktop "$out/test"` from this revision inside a disposable Plasma Wayland test system with no other Arpino process. This creates virtual devices, even for nested desktops. Check fresh launch with denied and allowed permissions, login, layout migration, tray visibility, pause and emergency release, a held drag during lock and device disconnect, and display sharing at integer and fractional scaling. Test an upgrade and rollback with the last trusted bundle. See [the Linux test inventory](../platforms/linux/PLAN.md#checks).

Reproduce faults and fix them before signing. Repeat preparation with a new output directory after a change. Physical keyboards and multi-monitor arrangements need separate hands-on checks.

## Sign and verify

Use a private GnuPG home with the Merisi Works release signing subkey. Keep the recovery export and revocation certificate offline. GnuPG normally asks for the passphrase with pinentry.

```bash
export GNUPGHOME="$HOME/.local/share/merisi-works/arpino-signing/gnupg"
scripts/linux/release-arch.sh sign "$out"
scripts/linux/verify-arch.sh "$out/signed/downloads/SHA256SUMS"
(cd "$out/signed/downloads" && sha256sum --strict -c SHA256SUMS)
```

Signing checks the commit, manifest and packages again. Each signature is verified against [the pinned fingerprint](../platforms/linux/arch/fingerprint) in an empty temporary keyring. The AUR recipe is tested offline with makepkg using the signed archive, then installed and removed in another disposable pacman root. The release scripts have no upload step.

## Publish after review

1. Verify that the reviewed commit is public in `merisiworks/arpino`. If merging changed it, start again at the actual commit. Check that the Linux tag is unused.
2. Create a GitHub **pre-release** using `linux-v0.3.0` at that exact commit. Leave **Set as the latest release** off so the Mac download stays current. Use [the Linux notes](../platforms/linux/release-notes.md). Attach only the seven files under `signed/downloads/`. Never attach the working directory, logs, signing home or recovery files.
3. Test both downloads and the signature instructions from an empty folder on a clean Arch Plasma system. Confirm the default GitHub release is still the current Mac build.
4. Only when both source URLs work, submit `signed/aur/PKGBUILD` and `signed/aur/.SRCINFO` to the [Arch User Repository](https://wiki.archlinux.org/title/AUR_submission_guidelines) as `arpino-bin`. Choose project-safe Git attribution and review the generated metadata. The AUR contains the recipe only. Test a clean build from the public URL before advertising the helper command.

If a key is lost or compromised, stop distributing new builds with that key. Publish a revocation and replacement fingerprint over independently controlled channels. Review key expiry before each release.
