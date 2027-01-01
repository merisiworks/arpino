# Arpino for Arch Linux

Use your keyboard to point, click, drag and scroll. Tap **Right Ctrl** for the grid or **Right Alt** for Quick Mode.

The [Arch preview](https://github.com/merisiworks/arpino/releases/tag/linux-v0.3.0) includes package `0.3.0-5`. The app shows `0.3.0-linux`. It uses the same pointing engine and settings format as [Arpino for Mac](https://github.com/merisiworks/arpino).

## Prerequisites

Use a fully updated **Arch Linux x86_64** system. Sign in locally to **KDE Plasma (Wayland)**. This preview does not support other distributions, other desktops, X11 or ARM.

| Requirement | How to check |
| --- | --- |
| x86_64 processor | `uname -m` shows `x86_64`. |
| KDE Plasma on Wayland | In Plasma, `echo "$XDG_SESSION_TYPE"` shows `wayland`. |
| KWin 6.8 or later, Qt 6.12 or later, glibc 2.44 or later | `pacman -Q kwin qt6-base glibc` shows the installed versions. |

If a library is too old, update the full Arch system. You do not need to install Swift.

For the pacman installation, you need Bash, curl, GnuPG with `--assert-signer` and permission to use `sudo pacman`. On an up-to-date system, use `sudo pacman -S --needed curl gnupg` to install missing tools. Pacman installs the [required libraries](arch/PKGBUILD.in).

Arpino needs access to your keyboard, pointer and `/dev/uinput`. Neither installer gives you these permissions. After installation, use `arpino --check` to see which permissions you need.

For the optional pause shortcut and screen sharing, you need `xdg-desktop-portal-kde`. The loupe also needs PipeWire.

## Install with pacman

Use one installation method. To install Arpino in your home folder, see [Install for one user](#install-for-one-user).

- If you installed Arpino with pacman, quit it from the tray.
- If you used the per-user installer, turn off **Open Arpino at login**. Quit Arpino. Run `./uninstall.sh` in the old bundle folder. This keeps your preferences.

The [Linux signing key](arch/arpino-linux-release.asc) has this [fingerprint](arch/fingerprint).

`F337 3F0E 3464 A86D A77B 1010 993E 042F AB85 2A29`

1. Compare it with the fingerprint from Merisi Works. If they differ, stop.
2. Run this block in Bash as your regular user. It downloads the package and verifies the signature in a temporary keyring. Only pacman needs administrator access.

```bash
(
  set -eu
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  cd "$work"
  base=https://github.com/merisiworks/arpino/releases/download/linux-v0.3.0
  pkg=arpino-0.3.0-5-x86_64.pkg.tar.zst
  key=F3373F0E3464A86DA77B1010993E042FAB852A29
  curl -fLsS "$base/$pkg" -o "$pkg"
  curl -fLsS "$base/$pkg.sig" -o arpino.sig
  curl -fLsS "$base/arpino-linux-release.asc" -o release.asc
  gpg --no-options --batch --homedir "$work" --dearmor < release.asc > release.gpg
  gpg --no-options --batch --homedir "$work" --no-autostart --no-auto-key-retrieve \
    --no-default-keyring --keyring "$work/release.gpg" --assert-signer "$key" --verify arpino.sig "$pkg"
  sudo pacman -U "./$pkg"
)
```

GnuPG can show a trust warning because the keyring is temporary. The command also checks the full fingerprint. **Stop if verification fails.** If pacman needs the key in its own keyring, ask your administrator to verify the key before installation.

## Start here

Run Arpino without sudo.

1. Run `arpino --check` as your regular user. For a per-user installation, use `~/.local/bin/arpino --check`. This check does not take control of the keyboard, move the pointer or change settings.
2. If a check fails, see [Device access](#device-access).
3. Open **Arpino** from the application menu. Look for the seven-dot hand in the tray. **Getting Started** opens on first launch.

### Find buttons and links

Desktop accessibility helps Arpino find controls in Firefox and other supported apps. **Other accessibility tools can also inspect controls across your account.** This setting stays on after you quit Arpino.

On the first page of **Getting Started**, select one option.

- To turn discovery on, select **Enable Desktop Accessibility…**. In the dialog, select **Enable Accessibility**. Then select **Next**.
- To continue without a change, select **Not now**.
- If desktop accessibility is already on, select **Next**.

You can [change this setting later](#find-controls-in-firefox-and-other-apps).

### Try the grid

New profiles start with Pointer Actions off. **Upgrades keep your saved setting.** If Pointer Actions are on, select **Turn Off Pointer Actions** in the tray before you practice.

1. Tap **Right Ctrl**. Release the key before you type.
2. Type the two letters over the practice button in order. The first selects the row. The second selects the column.
3. When the mark is on the button, press **Escape**.

**Pointer Actions also enable clicks in other apps.** With guidance off, Arpino can click when you release the third grid key.

To try a click, select **Turn On Pointer Actions** in the tray. Open the grid again. Select the target. Press **Space** to click it.

To repeat the guide, select **Getting Started** in the tray. You can also open Arpino again on an unlocked desktop while the same copy is idle.

### Pause or stop Arpino

The hand icon is solid when Arpino can control the pointer. It dims in preview or when you pause Arpino. An orange dot indicates a problem.

- **Escape** closes the current mode and releases a held mouse button.
- **Left Ctrl + Right Ctrl + Escape** requests emergency release and pauses Arpino. The tray also has **Emergency release**. Make sure Arpino has released the item.
- After emergency release, **Resume Arpino** keeps you in preview until you quit. A restart can enable clicks again. To clear the saved setting, select **Keep Pointer Actions Off at Next Launch**.

## Device access

**Other programs that run under your account can use the same input permissions.** They can read keystrokes or send input even when Pointer Actions are off. Do not grant these permissions on a shared or untrusted computer. If you are unsure, ask your administrator.

Run `arpino --check` without sudo. For a window with all seven checks, use `arpino --check --window` or **Check Permissions…** in the tray. Neither check changes your settings. From an extracted bundle, use `./build/arpino --check`.

| If this check fails | What to do |
| --- | --- |
| Keyboard or pointer | Find the `/dev/input/eventN` paths in the report. Use `/sys/class/input/eventN/device/name` to identify each device. Arpino needs read access to the devices it monitors. |
| Virtual input | Arpino needs read and write access to `/dev/uinput` to create virtual devices. If the file is missing, an administrator can load the module with `sudo modprobe uinput`. |
| Wayland or KWin | Sign in locally to **Plasma (Wayland)**. Changes to device permissions cannot correct a desktop or session error. |

### Temporary access on your own computer

Use the `acl` tools only for devices that failed the check. **`event7` is an example.** Replace `event7` with the device number from your report. Device numbers can change when you reconnect a device.

Make sure the device name is correct. Read the access control list for each device. If it already has special permissions, ask your administrator for help.

```bash
cat /sys/class/input/event7/device/name
getfacl -p /dev/input/event7 /dev/uinput
```

Run only the commands for missing permissions. Repeat the first command for each input device that needs read access.

```bash
sudo setfacl -m "u:$(id -u):r--" /dev/input/event7
sudo setfacl -m "u:$(id -u):rw-" /dev/uinput
arpino --check
```

If all checks pass, return to [Start here](#start-here). If Arpino stays paused after you correct the problem, select **Resume Arpino**.

These permissions can stay in effect after logout until the system creates the device files again. To remove them, quit Arpino first. Make sure each device number still identifies the same device. Remove only the entries you added.

```bash
sudo setfacl -x "u:$(id -u)" /dev/input/event7
sudo setfacl -x "u:$(id -u)" /dev/uinput
```

Never give all users write access to input devices. Omit device names, typed text, home paths and full terminal output from public bug reports.

## Point and click

The examples use US key names. Labels follow the current keyboard layout. The physical key positions stay the same.

| Goal | Default keys |
| --- | --- |
| Open the display grid | Tap Right Ctrl alone, then release it before typing. Tap it again for the front window. A third tap returns to the display. |
| Choose one of 4,096 spots | Type a row, a column, then a small cell. All three steps use the same 16 keys. Backspace goes back one step. |
| Change displays | `[` and `]` go to the previous and next display. |
| Click the mark | Space clicks once, Z double-clicks, N right-clicks and X middle-clicks. Hold the desired modifiers before the click key and through the press. |
| Choose another action | Page Down cycles left, right, middle, Back and Forward. V cycles one, two and three clicks. Page Up switches between a click and a move. Enter does the selected action. |
| Adjust the mark | An arrow moves it by one logical point, Shift+arrow by ten. You can also hold a click key, adjust the mark and release to act. Settings offers W A S D nudging after a short hold. |
| Change your mind | Backspace while holding the click key takes back the pending action. Escape closes the mode. A button press that already reached an app cannot be undone. |
| Keep clicking | B starts Continuous Grid on the display. Tab repeats the last click once per press. B again turns it off. |
| Switch modes | M enters Free Mode from a target in the grid or Quick Mode. G returns to the grid from Free Mode. |

The last selection uses this arrangement by default.

```text
A S D F
G H J K
L ; Q W
E R T Y
```

### Find controls in Firefox and other apps

**Getting Started** offers desktop accessibility even if Arpino still needs device permissions. An upgrade keeps your choice. It does not repeat the first-run guide.

1. Open **Settings → General → Control discovery**.
2. Select **Enable desktop accessibility**. In the dialog, select **Enable Accessibility**.
3. Close Settings. Switch to Firefox or another supported app.
4. Tap **Right Alt** to show labels. You can also select **Guided** for the grid.

If the app was open before you enabled discovery, wait a moment. Try **Right Alt** again. Some apps need a restart.

This setting stays on after you quit Arpino. Other accessibility tools in your session can inspect controls across apps. If you turn it off here, screen readers and other tools can lose access. Arpino does not change browser profiles or start a screen reader.

Pointer Actions, layout imports, resets and backups do not change desktop accessibility. **Check Permissions…** and `arpino --check` show its current state.

Each app controls which targets it shows to Arpino. Arpino can skip translucent controls, covered links or very large pages if it cannot verify a target. If no labels appear, tap **Right Ctrl** to use the grid.

### Guided or exact

Choose **Settings → General → Target guidance**. In **Guided**, Arpino looks for controls in the front window. If it can verify the only control in a square, it can move the pointer there. Clear **Move the pointer to the only control in the chosen cell** to keep just the outline. Press Tab or Shift+Tab to cycle controls. C searches nearby. Use a click key to confirm.

When a control is outlined after the second key, the 4×4 grid stays faintly visible. Type a third letter to refine your aim. An arrow moves the mark off the suggestion. With guidance **Off**, the third key performs the selected action on release. Tab can still request a control in the square.

### Quick Mode

Tap **Right Alt** alone. Type the label of a control in the front window, then press a click key. To narrow a crowded window, press Tab before typing a label and choose one of 16 areas. Backspace goes back. B keeps Quick Mode open when selecting checkboxes.

Use `/` to search available names without spaces, or `//` for the whole name. While searching, letters and digits are text. For a right-click, use Page Down and Enter. If names are missing or ambiguous, type a label instead. Arpino checks the target again just before acting. If a control has moved, changed, become disabled or been covered, choose it again.

Quick Mode and guidance use AT-SPI. Apps may expose buttons, links, checkboxes, radio buttons, non-password text fields and selectable rows or cells. Use a link’s label to choose it. Name search is limited to buttons, checkboxes and radio buttons. Arpino skips name lookup if it finds protected input. It does not request text-field contents. For a Shift-click range in an app that supports it, hold Shift and use the regular click key on the last row.

### Free Mode and drag

| Goal | Default keys |
| --- | --- |
| Steer | Hold W A S D, including two directions for a diagonal. Arrows make small steps. |
| Adjust speed | J gives quarter speed. K, L and the semicolon key give 2×, 4× and 8× speed. |
| Press a mouse button | Space, R and E are left, right and middle. Q and F are Back and Forward. Hold a button key to drag. |
| Scroll | M and comma scroll up and down. Period and slash scroll left and right. Tap for lines or hold to keep scrolling. |
| Finish | Enter clicks and leaves Free Mode. Escape releases the button and closes the mode. |

For a drag without holding a button key, choose a target and tap **U** to pick it up. You can also press U first, select the item with grid keys and then tap U. Choose the destination or steer with M. Tap U again to drop. The **Hold** gesture in Settings uses a held U and drops on release. Escape drops at the current position. Practise with a disposable item.

### Enlarge a square

1. In **Settings → General**, enable **Enlarge the chosen square** and choose 1.1× to 2.5×. Close Settings.
2. Choose **Share a Display for the Loupe…** in the tray and select one monitor in KDE. Enabling the setting or importing a profile does not start a capture.
3. In the display grid, select a square on that monitor. The magnified copy sits above or below it. The original stays clear, so the display stream cannot magnify the loupe itself. The mark and the click stay on the original display coordinates.

The loupe needs PipeWire and the KDE desktop portal. The portal supplies a display stream. Arpino activates the stream for the selected square, keeps a crop in memory and clears it when the view ends. No screenshots are saved. An outline, stale frames or a 30-second timeout return you to the ordinary grid. Backspace can bring back the small grid after a suggestion.

**Stop Sharing** in the tray ends the portal session. Opening Settings, pausing, locking, changing the display layout or quitting also ends sharing. To use the loupe again, choose a display again. A cancelled or unavailable share leaves the normal grid usable.

## Shortcuts and settings

Arpino pauses keyboard listening while **Settings…** is open. Valid edits save immediately. Undo with **Ctrl+Z**, redo with **Ctrl+Shift+Z**, and close Settings to use the saved keys. If two bindings conflict, fix both or choose **Discard Invalid Changes**. The invalid draft stays out of the file. If another editor changed the file, reopen Settings before saving.

- **General** controls guidance, the loupe, Open Arpino at login and file transfers. Launch at login is off by default and needs an installed copy. It uses the same saved Pointer Actions choice.
- **Shortcuts** sets a tap or double tap of a right modifier, a chord, or F13 through F20 for opening modes. Direct Free Mode starts unassigned. The earlier tray shortcut Ctrl+Shift+M is still available when it does not conflict. Choose a shortcut unused by the app in front. While idle, opening keys reach that app too. AltGr used for typing does not count as a tap.
- **Actions**, **Grid keys**, **Movement** and **Free Mode keys** let you remap keys, change the drag gesture and adjust movement or scrolling. Use **Record** to select a physical key.
- **Appearance** offers seven colorways, individual colors, a high contrast preview, edge glow and opening animation. Plasma’s Instant animation speed disables motion.

The default Arpino grid uses a light tint and keeps the screen behind it sharp. In **Settings → Appearance**, change **Background** or **Selection** to adjust just those fills. **Opacity** also affects labels and lines. Turn on **Blur behind grid** to request desktop blur on supported compositors.

### Pause from the keyboard

After installation, choose **Set Up Pause Shortcut…** in the tray and approve the shortcut in KDE. Arpino asks for Ctrl+Alt+Shift+P by default. The tray shows KDE’s actual assignment. It works even while paused. Arpino ignores the shortcut on the lock screen and while Settings is open.

Arpino reconnects to an approved assignment at launch. Change the assignment in **System Settings → Shortcuts**. For use inside an open mode, choose a single chord with a letter and at least two modifiers, including Ctrl or Meta. **Turn Off Pause Shortcut** clears Arpino’s choice. KDE may retain the assignment.

### Bring your settings forward

Arpino uses `$XDG_CONFIG_HOME/arpino/config.json`, normally `~/.config/arpino/config.json`. No file is required. The public format accepts partial settings, comments and trailing commas. Use a regular file up to 64 KiB. The Linux editor refuses symbolic links to the file or its containing settings directory.

```sh
arpino check                   # validate the current settings
arpino check ~/Downloads/my-arpino.json
arpino init                    # create a commented example only if absent
arpino defaults                # print all Linux defaults
arpino schema                  # print the matching JSON Schema
```

- **Upgrading from 0.2.1** keeps the existing file intact. Arpino reads earlier Linux and Windows profiles in memory. It also keeps Button Guidance if you changed it in the tray without creating a layout. Editing a legacy profile writes the public format and saves the original in `backups/`. Keep that original to return to a previous version. The first edit in a Settings session and each approved import or restore back up the previous file if it exists.
- **From a Mac**, export the settings, then use **Settings → General → Import…** on Linux. Review the changes and choose **Apply Import**. The public format keeps explicit shortcuts. `rightCommand` means Right Super, `rightOption` means Right Alt and `rightControl` means Right Ctrl. Omitted keys use Linux defaults. Older platform-specific Mac files go through a separate conversion. Check the review before accepting.
- **Export…** writes the current configuration to an unused JSON filename outside Arpino’s settings directory. It can export the defaults before your first edit. **Open Folder** shows the containing directory once the file exists. **Restore…** reviews a replacement, including a backup from an earlier Linux installation. The editor checks the selected file and the saved revision again before replacing anything.
- **Manual edits** take effect when the current mode and Settings close. Invalid reloads leave the last accepted settings active. If the file is invalid at launch, Arpino uses the last known good settings or defaults in preview. Run `arpino check` for line and column numbers.
- The separate Pointer Actions choice, login item, KDE assignment and display-sharing permission are outside the imported layout. Sharing always requires a new choice. Arpino keeps the Mac field `controls.askChromiumApps` for compatibility. Linux uses the controls the app exposes through AT-SPI.

### Desktop access and limits

Run as yourself in a local KDE Wayland session. Arpino needs keyboard and pointer access under `/dev/input` and read/write access to `/dev/uinput`. Those permissions are powerful. Neither installer grants them, changes groups, installs device rules or starts a service. Arpino watches login and lock notifications and uses a temporary KWin script to check the pointer and front window. `arpino --check --json` prints the passive access report.

Arpino observes key events while idle. During a mode it takes the keyboards together, passes unhandled keys through and returns them on exit. A mouse press can cancel a selection. Arpino cancels a waiting click if another app comes to the front or if you press a key that goes to your app, such as Home or an AltGr character. You can still click a background window to bring it forward. An unexpected input fault can leave the listener in preview even when Pointer Actions are saved on. Check the tray before enabling them again.

Use separate, non-overlapping displays. Keep the front window on one display for its grid, Quick Mode or guidance. A display layout change cancels the target. KWin decorations and apps with incomplete accessibility support may have no labels. Use the display grid there. A keyboard that also acts as a pointer on the same device node is excluded. Physical monitor seams, hotplug, AltGr and unusual keyboard layouts still need hands-on verification.

## Install for one user

Use this method to install Arpino in your home folder. You need the same [libraries](arch/PKGBUILD.in) and [device permissions](#device-access) as for the pacman package. You also need Bash, GnuPG with `--assert-signer`, GNU tar, zstd, binutils, coreutils, procps-ng and util-linux.

1. If you installed Arpino with pacman, [remove that copy](#update-or-remove) first. Otherwise, quit any open copy of Arpino.
2. From the [Arch preview](https://github.com/merisiworks/arpino/releases/tag/linux-v0.3.0), download these files into an empty folder.
   - `arpino-0.3.0-linux-x86_64.tar.zst`
   - `arpino-0.3.0-linux-x86_64.tar.zst.sig`
   - `arpino-linux-release.asc`
3. Compare the [Linux key fingerprint](arch/fingerprint) with the fingerprint from Merisi Works. If the fingerprints differ, stop.
4. Open a terminal in the download folder.
5. Run this block in Bash as your regular user. It verifies the signature before it extracts the archive.

```bash
(
  set -eu
  keys=$(mktemp -d)
  trap 'rm -rf -- "$keys"' EXIT
  dir=arpino-0.3.0-linux-x86_64
  test ! -e "$dir" && test ! -L "$dir" || { echo "Use a fresh download folder."; exit 1; }
  gpg --no-options --batch --homedir "$keys" --dearmor < arpino-linux-release.asc > "$keys/release.gpg"
  key=F3373F0E3464A86DA77B1010993E042FAB852A29
  gpg --no-options --batch --homedir "$keys" --no-autostart --no-auto-key-retrieve \
    --no-default-keyring --keyring "$keys/release.gpg" --assert-signer "$key" --verify "$dir.tar.zst.sig" "$dir.tar.zst"
  tar --zstd -xf "$dir.tar.zst"
  "$dir/install.sh"
)
```

Keep the extracted folder for removal. The installer puts Arpino in `$XDG_DATA_HOME/arpino`, usually `~/.local/share/arpino`.

After installation, go to [Start here](#start-here).

## Update or remove

Arpino does not update itself. Before an update, quit Arpino from the tray. Follow the installation instructions for the new release. Use the same installation method.

To remove Arpino, first turn off **Open Arpino at login**. Quit Arpino from the tray.

- **Pacman**. Run `sudo pacman -R arpino`.
- **Per-user installation**. In the extracted folder, run `./uninstall.sh`. The script removes only files that have not changed.

Remove any [temporary device permissions](#temporary-access-on-your-own-computer) you added. Both methods keep your settings. If Pointer Actions were on, Arpino can click again at the next launch.

To go back to an older version after a layout change, quit Arpino. Keep a copy of the current file. Restore the original backup before you open the older version.

## From a source checkout

Use Swift 6.4, a C++17 compiler, pkg-config, Wayland, libxkbcommon, Pango/Cairo, systemd, libpipewire, at-spi2-core and Qt 6 Widgets and Qt 6 D-Bus with the Wayland plugin. The packaged programs link the Swift runtime statically. They still use the desktop libraries. Installation uses Bash, binutils, coreutils, procps-ng and util-linux. Packaging also uses GNU tar and zstd. The release checker needs Python 3.14 or later.

Quit Arpino before the desktop or native checks. Their virtual keyboards and mice appear on the host even when the test windows run in a private KWin session. The portable tests can run while the tray is open.

```sh
scripts/linux/test.sh portable
built=$(scripts/linux/build.sh release)
scripts/linux/test.sh desktop "$built"
archive=$(scripts/linux/package.sh "$built")
scripts/linux/package-check.sh "$archive"
```

To test Firefox discovery at 145% and in fullscreen at 100%, install Firefox, Bubblewrap, dconf, KScreen and the Python GObject bindings. These checks run offline with a temporary profile, their own desktop settings and no input devices.

```sh
scripts/linux/firefox-check.py "$built"
scripts/linux/firefox-check.py "$built" --guide
scripts/linux/firefox-check.py "$built" --kiosk
scripts/linux/firefox-check.py "$built" --guide --kiosk
```

On Arch x86_64, the following optional steps create and test the native package from the same bundle. They use base-devel, pacman-contrib, desktop-file-utils and bubblewrap. The package test uses a disposable root with its own pacman database.

```sh
package=$(scripts/linux/package-arch.sh "$archive")
scripts/linux/package-arch-check.sh "$package" "$archive"
```

The desktop suite needs KWin, kscreen-doctor, the KDE desktop portal, Qt 6 Test, Python with PyGObject, GTK 4, D-Bus, libei 1.4 or newer, desktop-file-utils, the systemd XDG autostart generator, bubblewrap and access to `/dev/uinput`. It runs the native device tests, private desktops, settings and installer checks. The dual-display and overlay tests use libei only in the private virtual KWin. They check a primary click, a Shift-click on a list, cancellations and a replay of the native drag sequence over real GTK widgets. The suite prints the location of its logs and captures. For only the native device tests use `scripts/linux/test.sh native`. The commands above leave your installation alone. See `platforms/linux/PLAN.md` in the checkout for individual checks.
