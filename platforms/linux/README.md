# Arpino for Arch Linux

Use your keyboard to point, click, drag and scroll on **KDE Plasma with Wayland**. Arpino 0.3.0-linux is the first Arch preview for x86_64. It shares the pointing engine and settings format with [Arpino for Mac](https://github.com/merisiworks/arpino). Press and release **Right Ctrl** for the grid or **Right Alt** for Quick Mode.

**Before installing**, check that you are in a local Plasma Wayland session with KWin 6.8 or later. This build needs glibc 2.44 or later and Qt 6.12 or later. Other desktops, X11, ARM and other distributions are outside this preview. Use a fully updated Arch system. If a library is too old, upgrade Arch as a whole.

## Install with pacman

Quit any running copy from the tray. If you previously used the per-user installer, first turn off **Open Arpino at login** and use that bundle’s `./uninstall.sh`. Your preferences stay in place. Choose one installation method.

The [Arch preview](https://github.com/merisiworks/arpino/releases/tag/linux-v0.3.0) is a separate release from the Mac download. Check that the Linux signing fingerprint below matches the one published by Merisi Works. The commands need curl and a current version of GnuPG. They use a temporary keyring and verify the package before asking for administrator rights.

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

GnuPG can report unknown owner trust in this temporary keyring. The command checks the signing fingerprint explicitly. Stop on an error, an unexpected fingerprint or a failed signature. If your administrator requires a package signature in pacman’s own keyring, ask them to verify the release key and install the package under their policy.

## Device access

As your **ordinary desktop user**, run `arpino --check`. It tests access without taking over a keyboard, moving the pointer or changing any settings. If all checks pass, go to [Start here](#start-here). The tray also has **Check Permissions…**. Run the app without `sudo`.

Arpino needs to read the keyboards and pointing devices it monitors and use `/dev/uinput` to create virtual devices. Neither installer grants these rights. **Granting them to your account also lets other processes running as you read those devices or send input.** This includes activity outside Arpino, even while Pointer Actions are off. Avoid granting these rights on shared or untrusted machines. Ask your administrator if unsure.

- **Keyboard and pointer access**. The terminal check lists the numbered `/dev/input/eventN` nodes it could identify but could not read. Check which device each number currently represents in `/sys/class/input/eventN/device/name`. Device numbers can change on reconnection.
- **Virtual input**. If `/dev/uinput` is absent, an administrator can load the kernel module with `sudo modprobe uinput`. Run the check again.
- **Wayland or KWin**. Sign in locally to **Plasma (Wayland)**. Device permissions cannot fix a different desktop or a remote session.

For a temporary trial on your own computer, an administrator can use the `acl` tools on **only the devices that failed**. Here `event7` is an example. Replace it with a device you identified, check its current ACL with `getfacl`, and skip any command for access you already have. Keep existing access rules intact. If the device already has special ACLs, ask your administrator to adjust them.

```bash
cat /sys/class/input/event7/device/name
getfacl -p /dev/input/event7 /dev/uinput
```

After reviewing those paths, grant read access separately for each required input and grant virtual input access only if needed.

```bash
sudo setfacl -m "u:$(id -u):r--" /dev/input/event7
sudo setfacl -m "u:$(id -u):rw-" /dev/uinput
arpino --check
```

These grants are tied to the device nodes. They can survive logout until the nodes are recreated. Quit Arpino before removing them. To undo only entries you just added, check the device names again and use the same paths.

```bash
sudo setfacl -x "u:$(id -u)" /dev/input/event7
sudo setfacl -x "u:$(id -u)" /dev/uinput
```

Do not make devices world-writable. Keep device names, typed text, home paths and the complete terminal output out of public bug reports.

## Start here

1. Run `arpino --check` as yourself. It checks desktop access and shows whether Pointer Actions are saved on. In an extracted bundle use `./build/arpino --check`. Quit an older listener before starting another copy.
2. Open **Arpino** from the application menu. Look for the seven-dot hand in the tray. **Getting Started** opens on the first ordinary launch. Open it again from the tray, or launch the same copy again on an unlocked desktop while Arpino is idle.
3. On **Find buttons and links**, choose **Enable Desktop Accessibility…** and confirm to help Arpino find controls in Firefox and other supported apps. This applies to your account and lets other accessibility tools inspect controls too. Choose **Not now** to go straight to grid practice. If accessibility is already on, choose **Next**.
4. New profiles start in preview. **Existing users keep their saved Pointer Actions choice.** For practice without moving, clicking, dragging or scrolling, choose **Turn Off Pointer Actions** first.
5. Tap and release **Right Ctrl**. Type the two letters over the practice button in order. The first chooses the row, the second the column. In preview, press **Escape** when the mark is on the button.
6. To try a real click, use **Turn On Pointer Actions** in the tray. This also enables actions in other apps. Open the grid, aim again and press **Space** to click the marked target. With guidance off, releasing the third grid key can click immediately.

The hand is solid while the listener can act. It dims when paused or in preview. An orange dot indicates a problem. **Check Permissions…** in the tray or guide shows the same seven checks as `arpino --check --window`. It makes no changes. Use **Resume Arpino** after fixing access if the listener stays stopped.

**Escape** closes a mode and releases a held mouse button. **Left Ctrl + Right Ctrl + Escape** requests emergency release and pauses listening. The tray also has **Emergency release**. Check that any held item is free. After an emergency, Resume gives you preview for the rest of the run. Restarting can restore a saved opt-in. Choose **Keep Pointer Actions Off at Next Launch** to clear it.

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

The first page of **Getting Started** offers desktop accessibility even if Arpino needs device permissions. Choose **Enable Desktop Accessibility…** and confirm, or choose **Not now** to leave it off. Upgrading keeps your choice and does not repeat the first-run guide.

To change this later, open **Settings → General → Control discovery**, select **Enable desktop accessibility** and confirm. Close Settings, focus the app and tap **Right Alt** to show labels. You can also use **Guided** with the grid. If the app was already open, give it a moment to publish its controls and try again. Some apps need to be reopened.

This optional switch changes the desktop accessibility setting for your Linux account. Other accessibility clients in your session can inspect controls across apps. The setting stays on when Arpino quits. Turning it off in the same pane can affect screen readers and other tools. Arpino does not edit browser profiles or start a screen reader. The switch is separate from Pointer Actions and from layout imports, resets and backups.

**Check Permissions** and `arpino --check` show the current state. Apps decide which controls they expose. Arpino can skip translucent controls, covered links and very large pages when it cannot verify a target. If a page has no usable labels, **Right Ctrl** still opens the grid.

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

Arpino observes key events while idle. During a mode it takes the keyboards together, passes unhandled keys through and returns them on exit. A mouse press or an application switch can cancel a selection. An unexpected input fault can leave the listener in preview even when Pointer Actions are saved on. Check the tray before enabling them again.

Use separate, non-overlapping displays. Keep the front window on one display for its grid, Quick Mode or guidance. A display layout change cancels the target. KWin decorations and apps with incomplete accessibility support may have no labels. Use the display grid there. A keyboard that also acts as a pointer on the same device node is excluded. Physical monitor seams, hotplug, AltGr and unusual keyboard layouts still need hands-on verification.

## Update or remove

Quit Arpino before changing versions. To update a pacman installation, verify and install the newer package using its release instructions. Arpino never updates itself. For removal, turn off **Open Arpino at login**, quit from the tray and run `sudo pacman -R arpino`. Remove any temporary device permissions separately.

**Per-user alternative**. This archive needs the same libraries and device permissions. Download `arpino-0.3.0-linux-x86_64.tar.zst`, its `.sig` and `arpino-linux-release.asc` from the [same release](https://github.com/merisiworks/arpino/releases/tag/linux-v0.3.0). From the folder with those three files, run the following as yourself.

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

Run `~/.local/bin/arpino --check`, then open Arpino from the application menu. Keep the extracted folder and run `./uninstall.sh` from inside it to remove unchanged files. The program lives in `$XDG_DATA_HOME/arpino`, normally `~/.local/share/arpino`.

Both methods preserve your settings. A previously saved Pointer Actions choice can enable real clicks at the next launch. For a rollback after editing an older layout, quit Arpino, keep the current file and restore your original backup before opening the older version.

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
