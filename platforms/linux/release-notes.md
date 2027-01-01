# Arpino 0.3.1 for Arch Linux

Use your keyboard to point, click, drag and scroll on Arch Linux. Tap **Right Ctrl** for the grid or **Right Alt** for Quick Mode.

This preview shares its pointing engine and settings format with [Arpino 1.0.1 for Mac](https://github.com/merisiworks/arpino/releases/tag/v1.0.1). The Arch package is `0.3.1-1`. The app shows `0.3.1-linux`.

## What changed in 0.3.1

- If you switch apps or type a key that goes to the foreground app while a click is pending, Arpino cancels the click. This includes Home and AltGr characters.
- Releasing a key while holding Right Alt no longer leaves the grid stuck open.
- Continuous Grid keeps the next click when an Arpino action brings its intended window forward. This also works on displays with different scale settings.
- Optional blur now reaches the grid edges at fractional scales. The default grid still uses a light tint with blur off.
- Arpino resumes loading edits to `config.json` after you replace the settings folder.

## Prerequisites

- A fully updated **Arch Linux x86_64** system with a local **KDE Plasma (Wayland)** session.
- KWin 6.8 or later, Qt 6.12 or later and glibc 2.44 or later. Run `pacman -Q kwin qt6-base glibc` to see your versions.
- Bash, curl, GnuPG with `--assert-signer` and permission to use `sudo pacman`. On an up-to-date system, use `sudo pacman -S --needed curl gnupg` to install missing tools.
- Read access to the keyboard and pointer devices, plus read and write access to `/dev/uinput`. Neither installer gives you these permissions.

Pacman installs the [required libraries](arch/PKGBUILD.in). You do not need to install Swift.

The optional pause shortcut and screen sharing need `xdg-desktop-portal-kde`. The loupe also needs PipeWire.

## Install with pacman

To install Arpino in your home folder, see [Install for one user](README.md#install-for-one-user). Use one method only.

- If you installed Arpino with pacman, quit it from the tray.
- If you used the per-user installer, turn off **Open Arpino at login**. Quit Arpino. Run `./uninstall.sh` in the old bundle folder. This keeps your preferences.

The [Linux signing key](arch/arpino-linux-release.asc) has this [fingerprint](arch/fingerprint).

`F337 3F0E 3464 A86D A77B 1010 993E 042F AB85 2A29`

1. Compare it with the fingerprint from Merisi Works. If they differ, stop.
2. Run the [installation commands](README.md#install-with-pacman) in Bash as your regular user. They verify the signature before pacman asks for administrator access.

GnuPG can show a trust warning because the keyring is temporary. The commands check the full signing fingerprint. **Stop if verification fails.** If pacman needs the key in its own keyring, ask your administrator for help.

The pacman package, the per-user archive and `SHA256SUMS` each have a `.sig` file. The public key is `arpino-linux-release.asc`. The GitHub source archives need a separate build.

## First launch

1. Run `arpino --check` without sudo. For a per-user installation, use `~/.local/bin/arpino --check`. If a check fails, see [Device access](README.md#device-access). **Other programs that run under your account can use the same input permissions.**
2. Open **Arpino** from the application menu. Look for the seven-dot hand in the tray. **Getting Started** opens on first launch.

Desktop accessibility helps Arpino find buttons and links in Firefox and other supported apps. Other accessibility tools can then inspect controls across your account, even after you quit Arpino.

- To turn it on, select **Enable Desktop Accessibility…**. In the dialog, select **Enable Accessibility**. Then select **Next**.
- To skip this step, select **Not now**. If desktop accessibility is already on, select **Next**.

New profiles start with Pointer Actions off. **Upgrades keep your saved setting.** To practice without clicks, make sure Pointer Actions are off.

1. Tap **Right Ctrl**.
2. Type the two letters over the practice button.
3. Press **Escape** to close the grid.

To enable clicks in other apps, select **Turn On Pointer Actions** in the tray. For emergency release, press **Left Ctrl + Right Ctrl + Escape**. This pauses Arpino. A restart can enable clicks again.

## What to try

- If desktop accessibility is on, switch to Firefox. Tap **Right Alt** to show labels. To change the setting, open **Settings → General → Control discovery**.
- The grid has a light tint. For optional blur, go to **Settings → Appearance → Blur behind grid**.
- Move the pointer in Free Mode. Select controls by name in Quick Mode.
- Import a Mac layout in Settings. Review the changes before you apply them.
- To try the loupe, select a display in the KDE sharing dialog. Arpino keeps the cropped preview in memory.

## Update or remove

Quit Arpino before you install a newer signed package. To remove the pacman package, turn off **Open Arpino at login**. Quit Arpino from the tray. Run `sudo pacman -R arpino`. Your preferences stay in place.

Remove any temporary device permissions you added. See the [Linux guide](README.md#update-or-remove) for per-user removal and rollback.

## Known limits

This preview does not support other distributions, other desktops, X11 or ARM. Quick Mode and guidance depend on the controls each app makes available. If labels do not appear, use the grid.

Keep each window on one display. Avoid overlapping displays. A keyboard cannot open the grid if it shares one input device node with a built-in pointer.

For [bug reports](https://github.com/merisiworks/arpino/issues), include the Arpino version, Plasma version, keyboard layout and steps to repeat the problem. Omit typed text, screenshots, terminal output and personal paths. Report [security issues privately](https://github.com/merisiworks/arpino/security/policy).
