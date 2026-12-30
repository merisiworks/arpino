# User guide

This guide describes every mode and key in a new installation of Arpino. To install the app, read [INSTALL.md](../INSTALL.md) first.

Key names in this guide are those of a US keyboard. Arpino uses key positions, so the shapes and movements are the same on every layout. The app itself shows the names of your own layout. See [Keyboard layouts](#keyboard-layouts).

Delete is the key that deletes to the left. Many keyboards call it Backspace. The other Delete key has no job in Arpino, so it goes to your app.

- [Before you start](#before-you-start)
- [Open a mode](#open-a-mode)
- [The grid](#the-grid)
- [The window grid](#the-window-grid)
- [Quick Mode](#quick-mode)
- [Continuous Grid](#continuous-grid)
- [Free Mode](#free-mode)
- [Drag](#drag)
- [Settings](#settings)
- [Pause and quit](#pause-and-quit)
- [Timing](#timing)
- [Keyboard layouts](#keyboard-layouts)
- [VoiceOver](#voiceover)
- [Limits](#limits)

## Before you start

Arpino is an icon in the menu bar. It has no Dock icon.

Two switches decide what Arpino can do:

1. **The permission in System Settings.** Without it, Arpino cannot hear its keys. In macOS 27.3, the page has the name **System & App Protection Override**. In macOS 27.2, it is **Device Control and Data Access**.
2. **Pointer Actions** in the Arpino menu. While it is off, every mode is a preview: Arpino shows the target but does not move the pointer, click or drag. Arpino remembers your choice.

**Getting Started** opens at the first launch and helps you with both. It also opens at each launch without the permission. To see it at any other time, choose **Getting Started…** in the Arpino menu, or open the app one more time.

## Open a mode

| Key | Result |
| --- | --- |
| Tap Right Command | The grid opens on the display that has the pointer. |
| Tap Right Command again | The grid changes between the whole display and the front window. |
| Tap Right Option | Quick Mode labels the controls in the front window. |
| A shortcut that you choose | Free Mode starts. It has no shortcut at first. You can also press M in the grid or in Quick Mode. |

A tap is one press and release of that key alone, within 350 ms. If you press another key or a mouse button before the release, or scroll, Arpino ignores the tap and the key works as usual. So release Right Command before you type the first letter. Otherwise, your app gets a shortcut, such as Command-W. The keys on the left side never open a mode.

To choose other keys, go to **Settings → Shortcuts**. Each mode can have a tap, a double tap, one of the keys F13 to F20, or a key shortcut. For QMK, ZMK and Karabiner, read [Keyboards and firmware](keyboards.md).

**From mode to mode.** An opening key works in every open mode too. In the grid, for example, tap Right Option to change to Quick Mode. If a click is still on its way, the new mode opens after it. M and G wait for the click too, if its key is still down or if the mode stays open after the click. While you drag an item or hold a mouse button, the opening keys do nothing.

**What closes a mode.** The grid and Quick Mode close after a click. If you press B first, the display grid opens again after each click, and Quick Mode stays open after a click on a checkbox.

Escape closes every mode. It never begins a click, but it releases a mouse button that is down. A click with the mouse closes every mode too.

Command-Tab also closes every mode, because you then type somewhere else. So do the Spotlight, Apps and dictation keys in the top row of an Apple keyboard. After these keys, a drag goes on. But Command-Space is a click with Command while a mode is open. To open Spotlight with it, press Escape first.

**Spaces and Mission Control.** If you go to another space, the mode stays open. Quick Mode and the window grid then open again in the front window there. The display grid also works in Mission Control and App Exposé. Click a window or a space there, or [take a window to another space](#drag). Quick Mode has no labels there until your window is back at its place, and the window grid does not follow the window.

**Keys for the app in front.** While the grid or Quick Mode is open, a wrong letter does not type into your app. This ends when the click that closes the mode has put its button down. From then on, your keys go to the app. Before that, only the keys above and these ones go to the app or to macOS:

- a key that types nothing and has no job in the mode, such as Home
- a key with Control, Option or Command that has no job in the mode. Command-P prints, but Command-S belongs to Arpino, because S is a key of the grid. With Option, such a key can type a character.
- an arrow key with Control, Option or Command. In Quick Mode, all arrow keys go to the app.
- the shortcuts for a picture of the screen. ⇧⌘3 takes one with the overlay. After ⇧⌘4, the mode closes as soon as you press the mouse button.
- ⌃⌘Q, which locks the Mac

## The grid

Three keys reach one of 4,096 spots:

1. The first key picks one of 16 rows.
2. The second key picks one of 16 columns.
3. The third key picks one of 16 small cells inside that square.

All three steps use the same 16 keys. Rows go from top to bottom, and columns go from left to right, in this order:

```text
A S D F   G H J K   L ; Q W   E R T Y
```

The third step puts the same keys in a 4 by 4 block:

```text
A S D F
G H J K
L ; Q W
E R T Y
```

As you type, the grid removes everything outside your selection. You can type as fast as you want. The keys may overlap, and each one counts before the screen shows the one before it.

### Click

| Key | Action |
| --- | --- |
| Space | Click |
| Z | Double-click |
| N | Right-click |
| X | Middle-click |
| Return | Do the selected action |
| Page Down | Change the button of the selected action: left, right, middle, Back, Forward |
| V | Change its click count: one, two, three |
| Page Up | Change it to a pointer move without a click, or back |

Space, Z, N and X always do the same thing. The other four keys are for everything else: the overlay shows the selected action, for example *Return: Back button*.

**With modifiers.** Hold Command, Shift, Option or Control when you press a click key, and the click has the same modifiers. Shift-Space extends a selection, and Command-Space opens a link in a new tab. On macOS, a click with Control is a right-click.

**Before the third key.** You can click at any time. After two keys, Space clicks the center of the square, or the control that Arpino has outlined there. After one key, it clicks the center of the row. With no key, it clicks the center of the display.

**To take a click back.** A click key clicks when you release it. If you press Delete before that, there is no click. Delete then takes back this key and what you typed after it. Everything before it stays. This is also true for a third key that clicks. Only the outline of a control does not come back if you have moved the target away from it with an arrow key. Space then clicks the exact spot of the keys that you chose. Look at the mark before you click again.

**If something changes first.** A short time passes between the click key and the click. If you scroll in this time, or if another app comes to the front, Arpino clicks nothing. A note near the pointer says why. If the grid stays open, the overlay says why, and you can choose again. A key for your app or for macOS also cancels the click, for example Home, a shortcut or Command-Tab.

### Move the target

The arrow keys move the target by one point, and by ten points with Shift. Hold an arrow key to continue. This uses the key repeat of macOS. If that is off, press the key one time for each step. The overlay says how far the mark is from where you began, for example *Nudge · 12 points right, 4 points up*. This works at every step, also in the window grid. If no click key is down, Delete takes the whole movement back.

If your keyboard has no arrow keys, turn on W, A, S and D in **Settings → Behavior → Nudge**. Hold a click key for 180 ms, move the target with these keys, and release the click key to click. Press Escape to cancel.

### Change the selection

| Key | Action |
| --- | --- |
| Delete (Backspace) | Go back one step |
| `[` and `]` | Go to the previous or next display |
| Tab and Shift-Tab | Go to the next or previous control in the square |
| C | Find controls near the center of the selection |
| B | Start or stop [Continuous Grid](#continuous-grid) |
| M | Go to [Free Mode](#free-mode) at the target |
| U | Pick up the item at the target for a [drag](#drag) |
| Escape | Close the grid |

### Target guidance

Arpino can find the control near your target. It looks only in the [front window](#the-window-grid). Over another window, it outlines nothing, and a click key clicks your exact spot. Choose the behavior in **Settings → General → Target guidance**.

**Guided** is the default:

- When you pick a square that has one control, Arpino outlines it and moves the pointer to it. If Arpino could not check the whole window, there can be more controls. Then it only outlines this one. To always outline it without a pointer move, turn off **Move the pointer to the only control in the chosen square**.
- When the square has more than one control, Arpino outlines the first one. Press Tab to go to the next one, and Shift-Tab to go to the one before. If you press Tab while Arpino still looks for them, you also get the second control. If Delete or an arrow key has removed the outline, Tab begins with the first one again.
- When you type the third key, Arpino uses your exact spot. It can then outline a control that covers a part of this small cell.

**A click key clicks what the overlay marks when you press the key.** That is the outlined control, or your exact spot if no control is outlined yet. So you never have to wait, and a search that ends later cannot change your click. Arpino never clicks a control by itself. Immediately before the click, it checks that the control is still there and that nothing covers it. If this is not so, Arpino clicks nothing and says why.

**After Tab, the click waits.** A click key then means the next control, so the click waits until that one is outlined. M, U and the arrow keys wait for it too. If there is no control, Arpino clicks nothing and says why. Stop typing for 0.4 seconds. Then a click key means your exact spot again.

A click on a button goes to its middle. If the middle is outside your selection, the click goes to the nearest point of the button inside it. In a text field or a row of a list, it goes near your spot.

**Off** gives you the exact grid. When you release the third key, Arpino does the selected action at that spot. You can still ask for a control: after two keys, press Tab to outline the first control in the square, or Shift-Tab to outline the last one.

With both settings, you can also press C after one or two keys, and with **Guided** after the third key too. Arpino then looks farther around your selection and outlines the nearest control first. If it finds none, the overlay says why. [Troubleshooting](troubleshooting.md#the-grid-outlines-no-control) explains each message.

### Loupe

The loupe enlarges the chosen square while you pick the third key. Turn on **Enlarge the chosen square** in **Settings → General**, and give Arpino the Screen Recording permission there. macOS asks one more time when the loupe opens for the first time: choose **Allow**. If Arpino is on in System Settings and still asks for the permission, quit Arpino and open it again.

When Arpino outlines a control in the square, the loupe closes and the small grid fades but stays visible. You can still type a third letter to aim. Delete restores the grid at full strength and brings the loupe back. To always keep them, set **Target guidance** to **Off**.

The loupe enlarges from 1.1 to 2.5 times. It works in the display grid. Arpino keeps the pictures in memory only and then discards them. The loupe closes after 30 seconds.

## The window grid

Tap Right Command again while the grid is open. The grid then covers only the front window. The squares keep about the same size, so a small window has fewer rows and columns, down to one. Continuous Grid and the keys `[` and `]` work only in the display grid.

The front window is what gets your keys at that moment. It can also be a dialog, an open menu, Spotlight or the panel of a launcher.

A click in the window grid belongs to this window. A panel of the same app can lie above it, for example an inspector. If you choose a spot there, Arpino clicks nothing and says why. Use the display grid for such a panel. M takes the pointer to every spot.

If Arpino cannot read the front window, no grid opens. A note near the pointer then says why.

If the window moves, or if another one comes to the front, the grid opens again there. This also occurs when a shortcut of the app opens a dialog. What you typed before no longer counts. Stop typing for 0.4 seconds, and then begin again. Until then, keys do nothing, because you can still have typed them for the window before.

## Quick Mode

Tap Right Option. Arpino puts a label on each control that it finds in the front window: buttons, links, text fields, rows of a list, and the window's own controls. This also works in dialogs, popovers, open menus, the small windows of a browser, Spotlight, the Apps view, Control Center and on the desktop.

1. Type a label. Each label has one or two keys of the grid, and no label is the start of another.
2. Press Space to click, Z to double-click, N to right-click or X to middle-click. Return does the selected action.

You can type as soon as the labels show. A letter that you type before that does not count, and neither do the letters right after it. If this happens, stop typing for 0.4 seconds, and type the label from the beginning.

On a row or a wide button, the label mostly stands to the right of the name, so you can still read it. If a label does not fit on its control, a line connects them. If your label has no match, press Delete.

Modifiers work as in the grid: pick a row, and then press Shift-Space or Command-Space to add it to a selection. If you press Delete while you hold a click key, there is no click, and the label stays. If you have begun a search with `/` in the meantime, the search stays open instead. After a right-click with N, tap Right Option again to label the menu that opens.

| Key | Action |
| --- | --- |
| `/` | Search for a control by its name. Press it twice to accept only the whole name. |
| Tab, before you type | Choose one area of a crowded window |
| B, before you type | Stay open after each click on a checkbox. In a window without checkboxes, B does nothing. |
| M | Go to [Free Mode](#free-mode) at the chosen control |
| Arrow keys | Go to the app, for example to scroll |
| Delete (Backspace) | Go back one step |
| Escape | Close Quick Mode |

**Areas.** Tab divides the window into 16 areas, each with one key of the grid. Type the key, and only the controls in this area get labels. Delete goes back to the whole window. To get new labels at any other time, tap Right Option again.

**Search.** Press `/`, and then type a part of the name without spaces: `deleteaccount` finds *Delete Account*. You can do that at once, before the labels show. When one control is left, Arpino selects it, and Space clicks it. A control with exactly this name comes first: `save` selects *Save*, also if there is *Save As…*. With two slashes, only the whole name counts: `//save` never selects *Don't Save*.

During a search, letters and digits are text, so Z, N, X, V, B and M have no other job. To right-click, press Page Down one time, and then Return. To go back to the labels, press Delete until the text is gone. Then press it one more time, or two more times after two slashes.

If the search selects nothing, the overlay says why:

- *No names to search*: none of the labeled controls has a name that you can search for. Press Delete one time to go back, also if you have typed a long text.
- *Several controls have this name*: go back to the labels, and type the label.
- *This control has no label*: there was no free place for it, or a button in it takes the click. Use the grid, or press Tab before you type to choose a smaller area.
- *Some names are missing*: the app was too slow, or a name is too long. A part of a name can then fit more than one control, so type the whole name.
- *Some controls have no label*: there was no free place for them. The search knows their names all the same, so this alone changes nothing. But the same words also show if Arpino did not find every control, for example because the app was too slow. In that case, type the whole name. [Troubleshooting](troubleshooting.md#quick-mode-finds-few-controls-or-none) names all the reasons.
- *There may be another one*: you typed two slashes, and Arpino does not know every control and every name. It then selects nothing, also after the whole name.

Search finds buttons, links, checkboxes, radio buttons and the buttons that open a menu. For all others, such as a row of a list or an entry of a menu, type the label. Search compares letters and digits. It ignores capital letters, accents, spaces and signs. If your keyboard has no key for a letter, type its usual replacement: `o` for ø, `ae` for æ, `ss` for ß. The search takes only Latin letters, so for a name in Russian or Japanese, type the label. The overlay shows only the end of a long text, but all of it counts. Arpino keeps the names in memory only while Quick Mode is open. If you take a control to Free Mode, its name [stays for a moment longer](threat-model.md#reading-other-apps).

**Sliders.** The label of a slider stands on its knob, so a click there changes nothing. If the knob has moved since then, Arpino does not click. To move the knob, type its label, and then press M and U. Move it with the arrow keys, and press U to let go. Some apps do not tell where the knob is, for example Chrome, or the knob is out of view. Then the label stands in the middle, and a click sets the slider to that place.

**A menu that opens under the pointer.** Type the label of its button, press M, and then tap Right Option. The pointer is now on the button, so the menu opens, and its entries get labels.

**A page that moves.** You can scroll or press an arrow key while the labels are on the screen. The labels then go away. When the page stands still, new labels appear. Arpino waits up to 2 seconds for that. Stop typing for 0.4 seconds here too, and then type the new label from the beginning.

**A control that changes.** A control can still move or go away between your choice and the click. Arpino then clicks nothing. The overlay says why, and new labels appear in the same way.

With the new labels, the selected action and the area stay as they are. B stays on if there is still a checkbox. If *Picking checkboxes* is gone, press B again. The text of a search stays too. After you scroll, you can go on with it at once. After a click that Arpino has refused, stop typing for 0.4 seconds first. If no search is open, you can begin one with `/` at once.

**Another window.** Quick Mode goes along with the front window in the same way as the window grid. New labels then appear.

**No labels.** If Arpino cannot label the controls, it says why, and which keys can help. Press Return to open the window grid, or press Tab to choose a smaller area. A very small window has no room for them, so use the display grid there. If you have begun a search, press Delete first, and then stop typing for 0.4 seconds.

**Apps built on Chromium.** Some of these apps, such as Spotify, show their controls only on request. Arpino makes that request if the controls do not appear by themselves. To stop this, turn off **Ask apps built on Chromium to show their controls** in **Settings → General**.

## Continuous Grid

Press B in the display grid. After each click, a new grid opens.

- Release the third key to click. You do not need Space, and Arpino suggests no controls.
- You can type the next spot at once. If you are faster than the click, Arpino keeps your keys and uses them after it.
- Press Tab to repeat your last click. Each press is one click. If you hold Tab, it does not repeat.
- Press B again to stop, or Escape to close. Free Mode and a different display also stop it.

## Free Mode

Press M in the grid or in Quick Mode. The grid or the labels disappear, and you steer the pointer. If you have chosen a target, the pointer goes there first. If you have typed only a part of a label, or an unknown one, your target is not clear. Free Mode then does not open. To start Free Mode from anywhere, give it a shortcut in **Settings → Shortcuts**.

| Keys | Action |
| --- | --- |
| W, A, S, D | Move. Hold two keys for a diagonal. |
| Arrow keys | Move by exactly one point, or by ten with Shift |
| J | Move or scroll at a quarter of the speed |
| K, L, `;` | Move or scroll at 2, 4 or 8 times the speed |
| Space, R, E | Left, right and middle button |
| Q, F | Back and Forward button |
| M, `,` | Scroll up and down |
| `.`, `/` | Scroll left and right |
| U | Pick up the item under the pointer for a [drag](#drag) |
| Return | Click and leave Free Mode, for example to type in a field |
| G | Go back to the grid |
| Escape | Leave Free Mode |

The button keys work like the buttons of a mouse. Tap one to click. Tap it twice to double-click. Hold it while you move to drag. Modifiers that you hold at the press belong to the click. The click goes to the place where the pointer is when you press the key, also if your trackball still rolls.

If you have pressed a button key by mistake, keep it down. Steer away with W, A, S or D, and then release it, as with a mouse. If you release it quickly, it clicks where you pressed it, also if you have moved your mouse or trackball. Some apps act on the press itself, and nothing can take that back. Escape does not cancel this click either, because it releases the button at once.

Return clicks when you release it. You can still steer while you hold it, and the click goes to the place where the pointer is then. To cancel, press Escape before you release Return.

- The base speed is 600 points per second, and it builds up over 250 ms.
- Each press of a scroll key scrolls 3 lines, also a very short one. Hold the key to continue, and add J, K, L or `;` for another speed. An encoder that sends these keys works too. You can move the pointer with your mouse at the same time.
- Free Mode closes 10 seconds after you last pressed or released one of its keys. A key that you only hold does not count, except an arrow key, which counts with each step. A key for the app in front does not count either. While you carry an item with U, Free Mode stays open.
- The pointer stops at the edges of the display. To go to a different display, press G, and then `[` or `]`.
- All other keys go to the app in front. For example, Command-C and Command-V work as usual, but not while you carry an item with U.
- **Scroll and click together.** A page that moves under a click is a risk. If you press a scroll key and a button key at the same time, Free Mode closes and shows a short note. While you hold a drag, Arpino ignores the scroll keys.

You can change all 17 keys in **Settings → Shortcuts → Free Mode keys**. To steer with the arrow keys, for example on a navigation layer, choose them there. With Control, Option or Command, they are still shortcuts as usual. The speeds, the scroll amount and the closing time are in **Settings → Behavior**.

## Drag

Drag needs Pointer Actions. With the default setting, you do not hold a key:

1. Pick the item with the grid.
2. Press U to pick it up.
3. Pick the destination. One, two or three keys are enough.
4. Press U to drop it.

You can type these keys without a pause. Arpino does each step when macOS is ready for it. You can also press U first, and then pick the item. A second U then picks it up. If **Target guidance** is Off, or in Continuous Grid, a third key clicks. There, press U first, or after one or two keys. Hold Option or Command at step 2 if the app copies or moves the item with that key.

**Small steps.** While you hold the item, an arrow key moves it by one point, and with Shift by ten. The item starts exactly at its place, so you can set a slider or a divider point by point. If you drop it at once, nothing changes. But if you pick up something that cannot move, such as a button, a drop at the same place clicks it.

**From a label.** In Quick Mode, type the label of the item, and then press M and U to pick it up. Then press G for the grid, pick the destination, and press U. If you press M and U quickly, Arpino checks the control once more, as it does before a click. If you wait for more than 0.3 seconds after Free Mode opens, U picks up what is under the pointer by then. So look at the pointer first.

**With Free Mode.** In the display grid, press M between steps 2 and 4 to steer the item. If you have picked a destination with only one or two keys, M forgets it, and the item stays where it is. G brings the grid back.

**Other keys.** While you carry an item with U, all other keys stay with Arpino, also Command-C. Only these work as usual:

- an arrow key with Control, Option or Command
- Command-Tab and the shortcuts for a picture of the screen
- ⌃⌘Q, which locks the Mac and so ends the drag
- the keys for macOS in the top row, such as Mission Control and the volume
- ⌃⌥⌘P for Pause

**Knobs and 3D views.** Some apps hold the pointer in its place during such a drag. Steer as usual, or use the arrow keys. The knob or the view turns, although the pointer does not move. After U, the arrow keys stop as soon as their steps add up to the edge of the display or window. The movement keys of Free Mode have no such limit.

**Your own mouse.** Do not move the mouse while Arpino moves an item. If you do, the drag ends: Arpino lets go of the item where the pointer is, the mode closes, and a note says why. To drag by hand, hold the button of the mouse.

**To another space.** In the display grid, pick up a window by its title bar, press Control-Right Arrow, and drop it. You can also use Mission Control. Open it before or after you pick up the window, pick a space at the top, and press U.

A drag stays on the display where it began. An item that you steer stops at the edge. In the window grid, a drag stays in the window.

If you prefer to hold a key, choose **Hold to carry, release to drop** in **Settings → Shortcuts → Drag key**. You then hold U during the drag and release it to drop. If you have picked a destination, the item goes there first. You can also change the key there or turn it off.

Escape releases the item where it is. It does not move the item back.

## Settings

Each change in the Settings window counts at once, or as soon as the open mode closes. There is no Save button. To take a change back, press Command-Z. This works for all settings in the file, but not for **Open Arpino at login**, because macOS keeps that choice. In **Shortcuts** and **Behavior**, each group has a button **Restore Defaults**. **Appearance** has one for the whole pane.

The settings are in one text file that you can edit, comment and link from your dotfiles. Read [Settings file](configuration.md). Only Pointer Actions and the login item belong to this Mac, and are not in the file. In **General**, you can export a copy of the file, or import another one. Before an import, Arpino shows what changes. It keeps your old file beside `config.json`, as `config.json.before-import`. If there is already such a copy with a different text, the name also gets a number. The window shows the name after the import.

**Appearance** changes how the overlay looks. A picture of the overlay shows each change.

- **Colorway** sets all colors at once: Arpino, Monochrome, Solarized Light, Solarized Dark, Dracula, Terminal or Gorp. You can then change single colors.
- Each colorway has a high-contrast version. Arpino uses it while **Increase Contrast** is on in macOS.
- A new colorway replaces your own colors, also those of the high-contrast version. To get them back, press Command-Z.
- **Grid opacity** changes the grid only. The status, the marks and the labels of Quick Mode stay as they are.
- You can change the thickness of the lines and the size of the labels. Arpino refuses a color that makes the labels or the status hard to read.
- To stop all movement of the overlay, turn off **Animations**, or turn on **Reduce Motion** in macOS.
- When you know the keys, turn off **On-screen hints**. The overlay then shows only its state.

## Pause and quit

| Do this | Result |
| --- | --- |
| Escape | Closes the open mode. During a drag, it releases the item. |
| ⌃⌥⌘P | Pauses Arpino, or resumes it. This works in every mode, also during a drag. A pause releases every button that Arpino holds. |
| **Quit Arpino** in the menu | Releases every button, and then closes the app. |

Arpino reserves ⌃⌥⌘P while it runs, so these keys do nothing in other apps. If another app has reserved them first, they still pause Arpino, but only the menu resumes it. The menu then says so. Record different keys in **Settings → Shortcuts**.

A release is a request to macOS, and macOS can refuse it. The menu then offers **Release Mouse Button & Pause**, which asks again. After a drag that ends in an unusual way, check that the item is free.

After sleep, a screen lock, a user switch or a missing display, Arpino listens again by itself. If you paused it, it stays paused.

If something does not work, read [Troubleshooting](troubleshooting.md).

## Timing

| Event | Default | Change it in |
| --- | --- | --- |
| Tap of an opening key | 350 ms or less | Fixed |
| Time between the taps of a double tap | 400 ms or less | Fixed |
| Hold before W, A, S and D move the target | 180 ms | Settings → Behavior, 100–1,000 ms |
| Free Mode reaches its full speed | 250 ms | Settings → Behavior |
| Free Mode closes without use | 10 s | Settings → Behavior, 0 = never |
| Quick Mode waits for a page to stop | 2 s or less | Fixed |
| Pause in typing until keys count again | 0.4 s | Fixed |

**The pause in typing.** Sometimes, what you typed for is gone. For example, Arpino has refused a click, a letter has come before its label, or the window or the labels have changed. The same is true if Delete takes back a click and the keys after it, or if Delete leaves a search that has no names. The next keys then do nothing until you stop typing for 0.4 seconds. Otherwise, they could click something that you did not mean. In Quick Mode, only `/` counts at once, and begins a search. If Quick Mode has stayed open in the same window, the name that you type after it counts at once too.

## Keyboard layouts

Arpino reads key positions. The grid stays on the same physical keys on every layout, so the home row stays the home row.

On screen, Arpino shows the names that your layout prints. On a French keyboard, the first grid key shows Q. On a German keyboard, the double-click key shows Y. With a layout in another script, such as Japanese or Russian, Arpino shows the names of the Latin layout that you used last. If a layout prints the same on two keys, such as Vietnamese, Arpino shows the US names.

In Quick Mode's search, keys type what your layout types, also with Shift and Option. The digits of the keypad count too.

Automated tests cover 25 layouts on ANSI, ISO and JIS keyboards. They use the layout data from macOS. Nobody has tested a physical keyboard with a layout other than US. On an ISO keyboard, the key left of 1 only types into a search, and so do the extra keys of a JIS keyboard.

## VoiceOver

When a mode opens, VoiceOver reads the status of the overlay. It also says what a search has found, and why nothing was clicked. When the mode closes, VoiceOver goes back to its place in your app.

In Quick Mode, you can search by name without the labels. Tap Right Option, press `/`, and type a part of the name. When Arpino selects a control, VoiceOver says *Space to click*.

Close the windows of Arpino first, such as Settings. While one is open, VoiceOver goes there and not back to your app.

## Limits

- Arpino finds controls through macOS Accessibility. Some apps show few controls there or none. A part of a web page that only a script makes clickable has no label. A panel that does not get your keys, such as an inspector, has none either. The grid works in every app.
- A popover with nothing but buttons does not get your keys. Its buttons still get labels, but only where the popover lies over the front window.
- Quick Mode labels up to 256 controls and looks for them for 2 seconds at most. If some have no label, the status line says so. Press Tab to choose a smaller area.
- macOS draws its own alerts, for example the questions about permissions, above every other window. Quick Mode and the window grid do not open for them. The display grid does.
- While macOS protects typing, it hides your keys from Arpino. This occurs, for example, in a password field, or with Secure Keyboard Entry in Terminal. No mode opens at that time, and an open mode closes.
- Arpino has only an English interface.
