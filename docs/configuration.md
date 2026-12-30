# Settings file

Arpino keeps its settings in one file. You can read it, edit it, link it and share it. The Settings window changes the same file.

- [Location](#location)
- [Edit the file](#edit-the-file)
- [Dotfiles](#dotfiles)
- [Shortcuts](#shortcuts)
- [Grid](#grid)
- [Action keys](#action-keys)
- [Nudge](#nudge)
- [Drag](#drag)
- [Free Mode](#free-mode)
- [Controls](#controls)
- [Loupe](#loupe)
- [Appearance](#appearance)
- [Key names](#key-names)
- [Fixed keys](#fixed-keys)
- [Command line](#command-line)
- [Settings outside this file](#settings-outside-this-file)

## Location

```text
~/.config/arpino/config.json
```

Without this file, all settings have their defaults. Arpino makes the file when you change a setting for the first time, or when you click **Show in Finder** in the Settings window.

You can also make the file yourself. Every key is optional, so this is a complete file:

```jsonc
{
  // Open Quick Mode with two taps, and move faster in Free Mode.
  "shortcuts": { "quickMode": "doubleTap rightOption" },
  "freeMode": { "speed": 900 }
}
```

Arpino can also make a file that explains itself. It has every key with its default, and a comment for each one:

```sh
~/Applications/Arpino.app/Contents/MacOS/Arpino init
```

If you have a settings file already, this command does not change it. If Arpino is in a different folder, change the path.

## Edit the file

Save the file, and Arpino reads it again. The new settings count as soon as no mode is open. You do not have to restart Arpino.

- **Comments.** `//` and `/* */` are permitted, and so is a comma after a last value. Some editors mark comments in a `.json` file as errors. In VS Code, change the language of the file to **JSON with Comments**.
- **Changes from the Settings window.** Arpino changes only the text of the values that it sets. Your comments, the order of the keys and the layout stay. A key that is not in the file yet goes to the end of its object. If this object is on one line, its layout can change: each key then gets a line of its own. This occurs if the key is at the top level of the file, or if the line would get too long. If a value goes, the comments in its text go too, for example those in `drag` when you turn off the drag key. If an Undo takes a key out of the file, a comment between that key and its value goes too.
- **Controls that set several values.** A new colorway removes your own colors, also those in `highContrast`. The line thickness also sets `cellLineWidth`. One row of the colors can set up to three of them. If you record a key that has another job already, the two keys can change places.
- **Changes at the same time.** You can save the file in your editor while the Settings window is open. If you change different settings in the two, and your editor has the newest text of the file when you save, both changes stay. If you change the same one, the value from your editor stays, and the window tells you. This is also true while you still type a number, move a slider, choose a color or record a key in the window. There are two limits. Some disks, for example in a network, cannot exchange two files in one step. If the file is on such a disk, a change that another program saves at the very same moment can get lost. And if a program opens the file before Arpino replaces it, and writes into it after that, it writes into the old file.
- **Errors.** Arpino keeps the settings that it had. The Arpino menu and the Settings window show the line and the reason. A key that Arpino does not know is an error too, so a spelling mistake cannot stay hidden. So is a key that is in the file twice.
- **Errors when Arpino starts.** Until the file is correct, all settings have their defaults, and Pointer Actions stays off, also if it was on before. You can turn it on in the menu. Then the default keys click.
- **Size.** The file is UTF-8 text and at most 64 KB.

An editor that knows JSON Schema can complete the keys and check the values while you type. For this, the file needs the address of the [schema](config.schema.json). If Arpino made the file, the address is there already:

```jsonc
{
  "$schema": "https://raw.githubusercontent.com/merisiworks/arpino/main/docs/config.schema.json",
  "schemaVersion": 1
}
```

`schemaVersion` is the version of the file format. It is always 1, and you can leave it out.

Your editor downloads the schema from GitHub. Arpino never opens this address. VS Code downloads it only after you allow the address: put the cursor on it, press ⌘. and choose **Configure Trusted Domains...** and then **Trust URI**.

`Arpino check` finds more than an editor can: a key with two jobs, a shortcut that macOS uses or that has a modifier twice, and colors that make text hard to read. The [command line](#command-line) section shows how to use it.

## Dotfiles

The file, or its folder, can be a symbolic link into your dotfiles repository. Arpino reads and changes the file at the end of the link, and the link stays. If you change that file or a link, Arpino reads the file again.

- The file must belong to you or to the system. No other user can have permission to write it, also not in an access control list.
- The file can be read-only, for example in a Nix store. Arpino then uses it, and the Settings window cannot change it. The same is true if Arpino cannot write in the folder of the file.
- When Arpino saves a change, the file keeps its permissions and its access control list.
- Before an import, Arpino keeps a copy of the old file. If `config.json` is a link, the copy is in the folder of the link, and not in the folder of the file.
- If the file is in Documents, Desktop or iCloud Drive, macOS can ask you if Arpino may read that folder.

One file can be used on more than one Mac. The choice of [Pointer Actions](#settings-outside-this-file) is not in it, so a copied file never turns on clicks.

## Shortcuts

In this document, `shortcuts.grid` means the key `grid` in the object `shortcuts`.

| Key | Default | Job |
| --- | --- | --- |
| `shortcuts.grid` | `"tap rightCommand"` | Opens the grid |
| `shortcuts.quickMode` | `"tap rightOption"` | Opens Quick Mode |
| `shortcuts.freeMode` | `null` | Opens Free Mode |
| `shortcuts.pause` | `"control+option+command+P"` | Pauses and resumes Arpino |

A shortcut is one of these:

- **A tap of a modifier key:** `tap` or `doubleTap`, a space, and `rightCommand`, `rightOption`, `rightControl` or `rightShift`. One key can open only one mode, because one tap is also the start of two.
- **A key with modifiers:** `control`, `option`, `shift` and `command`, then a [key name](#key-names), with `+` between them. Use at least two modifiers. One of them must be `control` or `command`.
- **`F13` to `F20`**, alone or with modifiers. They do not need a modifier because almost no app uses them. Without modifiers, such a key can have no other job in a mode.

`null` turns off the shortcut for Quick Mode or Free Mode. The grid and Pause always have one, and Pause cannot be a tap. Arpino [reserves the keys for Pause](guide.md#pause-and-quit) while it runs. It refuses shortcuts that macOS uses for itself, such as ⇧⌘4 or ⌃⌘Q. For ⇧⌘Q and ⌃⌘Q, it looks at the position of Q on a US keyboard. If your layout has Q at another position, do not choose them. ⌃⌘Q always locks the Mac, also if a shortcut of Arpino has these keys on your layout.

```jsonc
{
  "shortcuts": {
    "grid": "F13",
    "quickMode": "control+option+shift+command+Q",
    "freeMode": "doubleTap rightShift"
  }
}
```

[Keyboards and firmware](keyboards.md) shows how to send these from a keyboard with QMK, ZMK or Karabiner-Elements.

## Grid

| Key | Default | Job |
| --- | --- | --- |
| `grid.keys` | `["A S D F", "G H J K", "L Semicolon Q W", "E R T Y"]` | The 16 keys that choose, as four rows of four [key names](#key-names) |
| `grid.repeatKey` | `"Tab"` | Repeats the last click in Continuous Grid |

`grid.keys` sets the order of the rows, columns and small cells, and of the letters in Quick Mode labels. It accepts letters, digits and punctuation keys, but not those with a [fixed job](#fixed-keys) in the grid. This example is for Colemak in the firmware:

```jsonc
{
  "grid": { "keys": ["A R S T", "D H N E", "I O Q W", "F P G J"] },
  // N is a grid key here, so another key has to right-click.
  "actions": { "rightClick": "K" }
}
```

## Action keys

These keys work in the grid and in Quick Mode.

| Key | Default | Job |
| --- | --- | --- |
| `actions.click` | `"Space"` | Clicks |
| `actions.doubleClick` | `"Z"` | Double-clicks |
| `actions.rightClick` | `"N"` | Right-clicks |
| `actions.middleClick` | `"X"` | Middle-clicks |
| `actions.confirm` | `"Return"` | Does the selected action. In Free Mode, it clicks and closes the mode. |
| `actions.nextAction` | `"PageUp"` | Selects click or move |
| `actions.nextButton` | `"PageDown"` | Selects the next mouse button |
| `actions.nextClickCount` | `"V"` | Selects one, two or three clicks |

One key has one job in the grid and in Quick Mode, and one job in Free Mode. The same key can have a job in both. To give a key another job, give its old job another key in the same save. [Fixed keys](#fixed-keys) shows the keys that you cannot use here.

In Quick Mode's search, letters and digits are text. If both `actions.click` and `actions.confirm` are letters or digits, Return does the selected action during a search.

## Nudge

| Key | Default | Job |
| --- | --- | --- |
| `nudge.step` | `1` | The length of a step in points, a whole number from 1 to 100. With Shift, an arrow key makes ten steps. |
| `nudge.wasd` | `false` | `true`: W, A, S and D nudge too while you hold a click key |
| `nudge.holdMilliseconds` | `180` | How long you hold a click key before W, A, S and D nudge, a whole number from 100 to 1,000 |

The arrow keys move the chosen spot, the item that you drag and, in Free Mode, the pointer.

## Drag

| Key | Default | Job |
| --- | --- | --- |
| `drag.key` | `"U"` | Picks up an item and drops it |
| `drag.gesture` | `"toggle"` | `"toggle"`: tap to pick up, tap to drop. `"hold"`: hold to carry, release to drop. |

If you do not want a drag key, write `"drag": null`.

## Free Mode

| Key | Default | Job |
| --- | --- | --- |
| `freeMode.keys.up` | `"W"` | Moves up |
| `freeMode.keys.left` | `"A"` | Moves left |
| `freeMode.keys.down` | `"S"` | Moves down |
| `freeMode.keys.right` | `"D"` | Moves right |
| `freeMode.keys.slow` | `"J"` | One quarter of the speed while you hold it, for the pointer and for a scroll key that you hold |
| `freeMode.keys.fast2x` | `"K"` | 2 times the speed |
| `freeMode.keys.fast4x` | `"L"` | 4 times the speed |
| `freeMode.keys.fast8x` | `"Semicolon"` | 8 times the speed |
| `freeMode.keys.leftButton` | `"Space"` | The left mouse button |
| `freeMode.keys.rightButton` | `"R"` | The right mouse button |
| `freeMode.keys.middleButton` | `"E"` | The middle mouse button |
| `freeMode.keys.backButton` | `"Q"` | The Back button |
| `freeMode.keys.forwardButton` | `"F"` | The Forward button |
| `freeMode.keys.scrollUp` | `"M"` | Scrolls up |
| `freeMode.keys.scrollDown` | `"Comma"` | Scrolls down |
| `freeMode.keys.scrollLeft` | `"Period"` | Scrolls left |
| `freeMode.keys.scrollRight` | `"Slash"` | Scrolls right |
| `freeMode.speed` | `600` | Points per second, more than 0 and up to 10,000 |
| `freeMode.easeInMilliseconds` | `250` | How long the pointer takes to reach that speed, a whole number from 0 to 2,000 |
| `freeMode.scrollLines` | `3` | Lines for each press of a scroll key, a whole number from 1 to 100 |
| `freeMode.scrollSpeed` | `600` | Points per second while you hold a scroll key, more than 0 and up to 10,000. The speed keys do not go above that either. |
| `freeMode.closeAfterSeconds` | `10` | Free Mode closes after this time without a key, up to 3,600. `0`: it stays open. |

The arrow keys move the pointer in [exact steps](#nudge). If you give one of them a job here, it does only that in Free Mode. With Control, Option or Command, an arrow key is a shortcut as usual. It goes to the app in front, unless it opens a mode or pauses Arpino.

`freeMode.keys.leftButton` can have the same key as `actions.confirm`. That key then clicks, and Free Mode stays open.

## Controls

| Key | Default | Job |
| --- | --- | --- |
| `controls.guided` | `true` | After you choose a spot, Arpino looks for a control there and suggests it. |
| `controls.moveToOnlyControl` | `true` | The pointer goes by itself to the only control in a chosen square, if Arpino could check the whole window. |
| `controls.askChromiumApps` | `true` | Arpino asks apps built on Chromium, such as Slack and Spotify, to describe their controls. |

## Loupe

| Key | Default | Job |
| --- | --- | --- |
| `loupe.enabled` | `false` | Shows the chosen square larger |
| `loupe.magnification` | `1.5` | How much larger, from 1.1 to 2.5 |

The loupe needs the Screen Recording permission. The file never makes macOS ask for it. To give the permission, use **Settings**.

## Appearance

The Settings window shows each change in a preview, so it is the easier place for colors.

| Key | Default | Job |
| --- | --- | --- |
| `appearance.colorway` | `"arpino"` | `"arpino"`, `"monochrome"`, `"solarizedLight"`, `"solarizedDark"`, `"dracula"`, `"terminal"` or `"gorp"` |
| `appearance.opacity` | `0.5` | The opacity of the grid, from 0.1 to 1. The status, the marks and the labels of Quick Mode stay as they are. |
| `appearance.translucent` | `true` | `true`: the screen behind the overlay is blurred. `false`: it stays sharp. How much shows through depends on `appearance.opacity`. |
| `appearance.hints` | `true` | Shows short instructions on the overlay |
| `appearance.animations` | `true` | The overlay moves when it opens and when you choose. Reduce Motion in macOS also turns this off. |
| `appearance.edgeGlow` | `true` | A colored light glows along the edge of the grid. |
| `appearance.fontSize` | `14` | The size of the labels in the grid, from 1 to 72 points. The status text has this size too, in every mode, but at least 11 and at most 28 points. The labels of Quick Mode have a fixed size. |
| `appearance.lineWidth` | `1.25` | The border, more than 0 and up to 10 points |
| `appearance.cellLineWidth` | `0.75` | The lines between the squares, more than 0 and up to 10 points |
| `appearance.markSize` | `16` | The mark at the target, from 6 to 64 points. On small cells it is smaller. |
| `appearance.markLineWidth` | `2` | The lines of the mark, more than 0 and up to 10 points, but at most a quarter of its size |
| `appearance.colors` | `{}` | Your own colors |
| `appearance.highContrast.lineWidth` | `2` | The border, more than 0 and up to 12 points |
| `appearance.highContrast.cellLineWidth` | `1.25` | The lines between the squares, more than 0 and up to 12 points |
| `appearance.highContrast.colors` | `{}` | Your own colors |

Arpino uses `highContrast` while **Increase Contrast** is on in macOS. Then the lines and the letters of the grid are opaque too. `appearance.opacity` applies only to the backdrop, the chosen square and the glow.

A colorway is a set of colors for both looks. To change some of them, write your own colors as `#RRGGBB` or `#RRGGBBAA`. All others come from the colorway:

```jsonc
{
  "appearance": {
    "colorway": "gorp",
    "colors": { "labels": "#F2EFEA", "clickMark": "#FFB547" }
  }
}
```

| Color | Where |
| --- | --- |
| `backdrop` | The background |
| `border` | The border of the grid, of the chosen square and of the loupe, the lines around the mark for a left click during a nudge, the ones during a drag, and the background of the badges |
| `lines` | The lines between the squares |
| `smallLines` | The lines between the small cells |
| `selection` | The chosen row or square, and the chosen label in Quick Mode |
| `foundControl` | The ring around a control that Arpino found, the lines between the areas, and the line from a label to its control |
| `labels` | The text of the labels, the border of those in Quick Mode, and the symbols in the marks |
| `status` | The text of the status line on the whole grid. On a card, it has the color of `labels`. |
| `labelPlate` | The background of the labels, of the status, and of the symbols in the marks |
| `outline` | The border of the labels in the grid, the dark edge of the marks, and the text of the badges |
| `clickMark` | The mark for a click, also while the drag key holds an item, and the mark of Free Mode |
| `moveMark` | The mark for a move without a click, the lines around it during a nudge, and the arrows of Free Mode |
| `dragMark` | The mark of Free Mode while you hold a button key and move |
| `otherButtonMark` | The mark for every other button than the left one, the lines around it during a nudge, and the mark for a held button in Free Mode |

The badges are the short words in a corner of the overlay, such as TARGET.

Arpino refuses colors that make text hard to read. It compares `labels` and `status` with `labelPlate`, `labels` with `selection`, and `outline` with `border`. Each contrast must be at least 4.5 to 1, and 7 to 1 in high contrast. Arpino checks this at full opacity. With a low `appearance.opacity`, the letters of the grid have less contrast, so look at the preview.

## Key names

A key name is the name of a position on a US keyboard, whatever your layout prints there.

- `A` to `Z`, `0` to `9`, `F1` to `F20`
- `Space`, `Return`, `Tab`, `Delete`, `PageUp`, `PageDown`
- `ArrowUp`, `ArrowDown`, `ArrowLeft`, `ArrowRight`
- `Semicolon`, `Quote`, `Comma`, `Period`, `Slash`, `Backslash`, `LeftBracket`, `RightBracket`, `Minus`, `Equal`, `Grave`

`Delete` is the key that deletes to the left. Many keyboards call it Backspace. The other Delete key has no job in Arpino.

If macOS treats your keyboard as an ISO keyboard, `Grave` is the key beside the left Shift key. The key left of 1 has no name there, and it only types into a search.

## Fixed keys

These jobs have no setting. A dash means that the key has no fixed job in that mode.

| Key | Grid | Quick Mode | Free Mode |
| --- | --- | --- | --- |
| Escape | Closes the grid | Closes Quick Mode | Closes Free Mode |
| Delete | Goes back one step | Goes back one step | – |
| Tab | Goes to the next suggested control | Divides the window into areas | – |
| Arrow keys | Move the chosen spot in steps | – | Move the pointer in steps, if they have no job in `freeMode.keys` |
| [ and ] | Go to another display | – | – |
| B | Starts and stops Continuous Grid | Lets you choose more than one checkbox | – |
| C | Finds a control near the chosen spot | – | – |
| M | Opens Free Mode | Opens Free Mode | – |
| G | – | – | Goes back to the grid |
| / | – | Starts a search by name | – |

These rules follow from the table:

- **`grid.keys`:** letters, digits and punctuation, but not B, C, M, `[` and `]`. With `Slash` as a grid key, Quick Mode has no search by name.
- **`actions` and `drag.key`:** every key that is not in the table.
- **`grid.repeatKey`:** the same keys, and `Tab`, because Continuous Grid suggests no controls.
- **`freeMode.keys`:** every key but `G`. `M` can only scroll.

The keys of `actions.confirm` and `drag.key` work in the grid and in Free Mode, so they can have no other job in either. The only exception is `freeMode.keys.leftButton`, which can have the key of `actions.confirm`.

## Command line

The program inside the app can make, check and print settings files. It opens the app only if you give no command.

```sh
~/Applications/Arpino.app/Contents/MacOS/Arpino check
```

If you use it often, put a link to it into a folder of your `PATH`.

| Command | Result |
| --- | --- |
| `Arpino init` | Makes your settings file with every key, its default and a comment. A file that is there already stays as it is. |
| `Arpino check [FILE]` | Prints one line for each error, as `FILE:LINE:COLUMN: message`, and at most 100 of them. If there is none, it prints `FILE: No errors.` Without `FILE`, it checks your settings file. |
| `Arpino defaults` | Prints the file that `Arpino init` makes |
| `Arpino schema` | Prints the JSON Schema |
| `Arpino --version` | Prints the version |
| `Arpino --help` | Prints this list |

The exit status is 0 if there is no error and 1 if the file has errors. It is 2 if the command is wrong, or if a file cannot be read or written. If the text is not correct JSON, `check` shows only the first place that is wrong. If a key is in the file twice, `check` looks only at the last one. Correct these errors first, and use the command again. You can use `check` before you commit your dotfiles.

## Settings outside this file

Some choices belong to one Mac, so they are not in the file:

- **Pointer Actions.** A copied file must never turn on clicks.
- **Open Arpino at login.** macOS keeps this choice.
