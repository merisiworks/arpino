# Changelog

This file lists every change that a person can see. The newest version is first. Version numbers follow [Semantic Versioning](https://semver.org).

## Arch Linux 0.3.1

The [Arch Linux preview](platforms/linux/release-notes.md) brings the pointing engine and settings format to KDE Plasma on Wayland. Linux releases have their own version numbers.

- Arpino cancels a pending click if another app comes to the front. You can still bring a window forward with a click and keep using Continuous Grid.
- Continuous Grid follows the intended window on displays with different scale settings.
- Typing an AltGr character or pressing a key that goes to your app, such as Home, cancels a pending click.
- Releasing a key while holding Right Alt no longer leaves the grid stuck open.
- If you turn on background blur, it now reaches the grid edges at fractional display scales.
- Arpino resumes loading edits to `config.json` after you replace the settings folder.

## 1.0.1

First public release. Install the notarized app from [GitHub Releases](https://github.com/merisiworks/arpino/releases) or [Homebrew](INSTALL.md).

When Arpino outlines a control after the second grid key, the small grid stays faintly visible. Type a third letter to adjust your aim.

## 1.0.0

Initial development release, for Apple silicon Macs with macOS 27.2 or later.

### Point

- **Display grid.** A tap of Right Command opens it. Three keys reach one of 4,096 spots on the display.
- **Window grid.** A second tap limits the grid to the front window.
- **Quick Mode.** A tap of Right Option puts a label on each control of the front window, up to 256. `/` searches by name. It also works in dialogs, menus and Spotlight.
- **Free Mode.** M starts it at the chosen target. Steer with W, A, S and D, at one quarter to eight times the speed.
- **Target guidance.** Arpino outlines a control near your target and waits for you to confirm it.
- **Exact steps.** An arrow key moves the target, the pointer or a dragged item by one point, or by ten with Shift.
- **Loupe.** It enlarges the chosen square, so that you can aim at something small. Optional.

### Act

- Click, double-click, right-click and middle-click, each with its own key.
- One more key does the action that you select: any of five buttons, one to three clicks, or a pointer move without a click.
- Hold Shift, Command, Option or Control with a click key, and the click has them too.
- Drag with two key presses, with nothing held in between.
- Scroll in four directions.
- **Continuous Grid** keeps the grid open for many clicks.

### Make it yours

- Open a mode with a tap or a double tap of a right modifier key, with a shortcut, or with F13 to F20 alone.
- Choose your own action keys, Free Mode keys and grid keys.
- Seven colorways, or your own colors. A live preview shows each change.
- A change in Settings counts at once, or as soon as the open mode closes. Undo takes back each change of the settings file. Import, export or restore your settings there.
- One settings file with comments and a JSON Schema. It can be a link to your dotfiles. The Settings window leaves the rest of your text as it is.
- `Arpino check` finds each error in the file, and `Arpino defaults` prints every setting with its default.
- Key names as your keyboard layout prints them. Tests cover 25 layouts on ANSI, ISO and JIS keyboards.

### Stay safe

- Every mode is a preview until you turn on **Pointer Actions**.
- Arpino checks a control again immediately before a click. If a click there does not reach it any more, Arpino does not click.
- **Pause** releases every button that Arpino holds.
- **Getting Started** shows the way to the permission of macOS, the first grid and the first click.
- No network code, no account, no analytics.
