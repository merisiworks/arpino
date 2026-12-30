# Troubleshooting

Open the Arpino menu first. The top lines say what Arpino is doing and what to do next. To reach the menu bar from the keyboard, press ⌃F8 (Fn+⌃F8 on a laptop).

If something looks stuck, press ⌃⌥⌘P or choose **Pause Arpino** in the menu. Arpino then asks macOS to release every mouse button that it holds, and it stops. Press ⌃⌥⌘P again to go on.

If ⌃⌥⌘P pauses Arpino but does not resume it, another app has reserved these keys. The line below **Resume Arpino** in the menu then says so. Choose that item, and record different keys in **Settings → Shortcuts**.

- [The opening key does nothing](#the-opening-key-does-nothing)
- [A mouse button may still be held](#a-mouse-button-may-still-be-held)
- [Arpino asks for a permission that is already on](#arpino-asks-for-a-permission-that-is-already-on)
- [Arpino shows the target but does not click](#arpino-shows-the-target-but-does-not-click)
- [The grid outlines no control](#the-grid-outlines-no-control)
- [A mode does not open, or closes by itself](#a-mode-does-not-open-or-closes-by-itself)
- [Quick Mode finds few controls or none](#quick-mode-finds-few-controls-or-none)
- [Arpino does not start](#arpino-does-not-start)
- [Arpino does not quit](#arpino-does-not-quit)
- [The settings file has an error](#the-settings-file-has-an-error)
- [A change in Settings is not saved](#a-change-in-settings-is-not-saved)
- [Get help](#get-help)

## The opening key does nothing

Tap the key alone, for 350 ms or less. Then compare the top of the menu with this table.

| The menu says | Do this |
| --- | --- |
| *Arpino paused* | Choose **Resume Arpino**, or press ⌃⌥⌘P. |
| *Starting Arpino…* | Wait a moment. Your keys go to the app in front until Arpino is ready. If the message stays, choose **Pause Arpino**, and then **Resume Arpino**. These items are gray while the line below says *Reading the settings file*. If that line stays, the disk or the network folder with this file does not answer. |
| *Arpino lost its permission* or *Arpino needs your permission* | Choose **Check Permissions…**. A small window beside System Settings then shows you the steps. |
| *macOS lets Arpino control only some apps* | Choose **Check Permissions…**, and follow the steps in the small window: remove Arpino from the list with **−**, and add it again with **Override System Protections**. |
| *Arpino found no active display* | Connect a display, or wake it. Arpino then starts by itself. |
| *Secure typing is on* | Leave the password field, or go to another app. macOS hides keys from all apps while you type a password, or while Terminal uses Secure Keyboard Entry. If the line stays in every app, an app in the background still protects its typing, for example a password manager. Quit that app, or log out and in again. |
| *Arpino is trying to listen again* | Wait. Arpino continues by itself. |
| *Arpino stopped trying* | Choose **Resume Arpino**. |
| *A mouse button may still be held* | See [the next section](#a-mouse-button-may-still-be-held). |

If the menu says that Arpino is ready:

- **With Sticky Keys on**, macOS can keep a tapped modifier for the next key. Keep Sticky Keys on, and choose **Record Shortcut** in **Settings → Shortcuts**, for the grid and for Quick Mode.
- **With Slow Keys on**, a short tap never reaches Arpino. Choose **Record Shortcut** here too.
- **With a remapping tool or your own firmware**, read [Keyboards and firmware](keyboards.md).
- **With a different keyboard layout**, a shortcut can have the keys ⌃⌘Q, which lock the Mac. Then it opens nothing, and the menu says so. Choose a different shortcut in **Settings → Shortcuts**.
- **After a remapping tool has crashed or quit in the middle of a press**, macOS can still count that key as held. A tap then opens nothing. Press that key one more time.

**Siri opens too.** macOS can open Siri when you press a Command key two times. Two taps of Right Command also open the grid of the front window. In **System Settings → Siri → Keyboard shortcut**, choose a different shortcut, for example **Press Left Command Key Twice**. As an alternative, give the grid a different key in **Settings → Shortcuts**.

If you cannot find the icon, open **Arpino** from Applications. If it was open already, **Getting Started** opens. If no window opens, Arpino has just started. To have it after each start of your Mac, turn on **Open Arpino at login** in **Settings → General**.

## A mouse button may still be held

Arpino ended a click or a drag, and macOS has not confirmed that the mouse button is up. Until then, no mode opens and your keys go to the app in front. That app can still hold the item, so a pointer movement can move it.

1. Wait a moment. The message normally goes away by itself.
2. If you turned off the permission of Arpino, turn it on again. Arpino needs it to release the button.
3. If the message stays, click one time with your mouse or trackpad. That releases the button too, and a held item drops at the pointer.
4. Press ⌃⌥⌘P, or choose **Release Mouse Button & Pause** in the menu. Arpino then asks macOS again. You can do this more than one time.

After step 4, Arpino stays paused. When the message is gone, press ⌃⌥⌘P or choose **Resume Arpino**.

## Arpino asks for a permission that is already on

macOS connects the permission to the signature of the app. If a new build has a different signature, the entry in System Settings is out of date. It looks right, but it does not count for the new build.

1. Choose **Open System Settings** in Getting Started, or **Check Permissions…** in the Arpino menu. System Settings opens on the right page. In macOS 27.3, its name is **System & App Protection Override**. In macOS 27.2, it is **Device Control and Data Access**.
2. Select **Arpino** in the list, and click **−**.
3. Add Arpino again. The small window beside System Settings shows you the steps.

Arpino then starts by itself. If you use macOS 27.2 and Arpino is not in the list, quit System Settings, and choose **Check Permissions…** again.

To keep the permission from build to build, sign each build with the same certificate. See [INSTALL.md](../INSTALL.md#build-from-source).

## Arpino shows the target but does not click

The overlay says *Clicks off*, because **Pointer Actions** is off. Choose **Turn On Pointer Actions** in the menu. If that item is gray, the line below it says why.

Arpino remembers your choice. If Pointer Actions is off although you turned it on, the settings file had an error when Arpino started. Pointer Actions comes back when the file is right. Until then, all keys have their defaults.

## The grid outlines no control

Arpino outlines a control only if it is in the front window, and if its app describes it to macOS Accessibility. You can always click the exact spot with a click key.

| The overlay says | What it means |
| --- | --- |
| *No target here* | There is no control in the square or the small cell that you chose. Press C to look around it. |
| *No nearby target* | There is no control around it either. |
| *Outside the front window* | Your choice is outside the window that gets your keys. Arpino looks for controls only there. |
| *Couldn't check the whole window* | Arpino found no control, but it could not look everywhere. The app was too slow, or it did not tell everything about its controls. Press C to try again. If the message comes back, click the exact spot. |
| *Couldn't search this window* | The front window has changed, or Arpino cannot read it. |
| *Target changed or covered* | Arpino clicked nothing. The control had moved, or something covered it. Choose again, or press C. |
| *The app answered too slowly* | Arpino clicked nothing, because the app did not confirm the control in time. Choose again, or press C. |

## A mode does not open, or closes by itself

Arpino gives the reasons in bold below in a note near the pointer. The top lines of the menu say them too.

**Free Mode closed: scroll and button keys were pressed together** (or *scroll and drag keys*). A page that moves under a click is a risk, so Arpino closes Free Mode. If you pressed the scroll key first, Arpino clicked nothing. If you pressed the keys at almost the same time, a click or a drop is possible. Look at the result before you try again.

**Free Mode closed: the pointer is on another display.** Free Mode moves and scrolls only on the display where it opened. You took the pointer to another display with the mouse, and then you pressed a key of Free Mode. Open Free Mode again. It then works on the display with the pointer.

**Nothing was clicked: another key came before the click.** You confirmed a click. Before the mouse button went down, you pressed a key for the app or for macOS, such as Home, Command-P or Command-Tab. That key can have changed what is on the screen. Next time, wait for the click.

**Nothing was clicked: the page was scrolled before the click.** You confirmed a click, and then the wheel or the trackpad scrolled before the mouse button went down. Something else can be at that place now. Look at the screen, and choose the spot again.

**Nothing was clicked: another app came to the front first.** An app can come to the front by itself, for example at the end of its launch. The click would then go to that app. Look at the screen, and choose the spot again.

**Nothing was clicked: the front window may have changed or may be covered.** A click in Quick Mode or in the window grid belongs to the front window. Immediately before the click, this window had moved or closed, or something else covered the spot. That can also be a panel of the same app, such as an inspector, or a popover that has just opened. Look at the screen, and choose the spot again. To click in such a panel, use the display grid.

**Nothing was clicked: the control may have moved.** This note comes when you pick up a chosen control for a drag. It also comes in Free Mode, if you opened it with M at a chosen control. Arpino asks the app about a control again immediately before the mouse button goes down. The control had moved, something covered it, or the app answered too late. Some pages move by themselves while they load. A swipe at the moment of the click has the same effect. Wait until the page stands still, and choose the control again.

The grid and Quick Mode stay open in this case, and the overlay gives the reason. In Quick Mode, it says *The control changed · Nothing was clicked* or *The app didn't answer · Nothing was clicked*, and new labels appear. For the grid, see [the table above](#the-grid-outlines-no-control).

**Drag ended: the front window may have changed or may be covered.** A drag in the window grid also belongs to the front window. If you had picked up the item, Arpino dropped it where it was. Look where it is. To drag from one window to another, use the display grid.

**Drag ended: the pointer was moved by hand.** Arpino moved an item, and at the same time the mouse, trackball or trackpad moved the pointer. Arpino then let go of the item where the pointer was. Look where it is. Keep your hand away from the mouse until the item is at its place, or drag with the button of the mouse.

**The pointer did not move: an app may hold it, or this Mac is very busy.** Before a click on a control or in a window, Arpino moves the pointer there. Then it waits until this movement has passed all other programs that listen to the mouse. If this takes more than half a second, Arpino closes the mode and clicks nothing. Some games and remote desktops keep the pointer in one place. A program that changes the movements of the mouse can also stop it. In other apps, wait until the Mac is less busy, and try again.

**Not all clicks were made: check the result before you try again.** The clicks of a double or triple click must follow each other quickly. If the Mac is very busy, the next one can come too late, and the app would take it for a new click. A program that changes the events of the mouse can also hold up a click, and macOS can refuse one. If the first click puts the cursor in a password field, macOS protects typing, and Arpino makes no second one. Arpino then stops. The first click can have reached the app. Look at the result before you try again.

**Drag ended: macOS did not confirm the move, so check where the item is.** Arpino moved the item, but macOS did not confirm the move in time. This can happen when the Mac is very busy, or when another program changes the events of the mouse. Arpino then released the item. It can be at the destination or on the way there. Look where it is.

**Nothing opened: Arpino found no front window that it can read.** Quick Mode and the window grid need a window in front. An app can have none, for example after you close its last window, and a busy app can answer too late. macOS also draws some alerts itself, such as a question about a permission, and Arpino cannot read them. Use the display grid there. Otherwise, click a window and try again.

**Nothing opened: the front window is on more than one display.** Move the window to one display, or use the display grid.

**Nothing opened: the front window is too small for the grid.** For example, a menu with one entry has no room for a grid. Use Quick Mode or the display grid.

In these cases, a mode closes without a note:

- You press a button of your mouse or trackpad. This also ends a drag.
- You press Command-Tab, or the Spotlight, Apps or dictation key in the top row of an Apple keyboard. A drag goes on after these keys.
- You have pressed no key of Free Mode for 10 seconds. You can change this time in **Settings → Behavior → Close after**.
- Something about the displays has changed, or one of the accessibility options for them, such as Reduce Motion.
- The Mac goes to sleep, somebody locks it, or macOS protects typing.

A mode stays open when you go to another space or open Mission Control.

Quick Mode and the window grid do not close when their window moves, or when another window comes to the front. They open again in the front window, and you begin again there. In Quick Mode, the labels also go away when you scroll. New labels appear when the page stands still. In Mission Control, there are no labels until your window is back at its place, and the window grid does not follow the window. Use the display grid there.

## Quick Mode finds few controls or none

Quick Mode can label only the controls that an app describes to macOS Accessibility. The grid works in every app and on everything that you see.

| The overlay says | Do this |
| --- | --- |
| *No controls found* | The app does not describe its controls. This is usual in games. Press Return for the grid. |
| *No controls in this area* | Press Delete to go back to the whole window. |
| *All controls are covered* | Something lies over the controls, for example a window of a different app. Move it away, and open Quick Mode again. |
| *Couldn't check the whole window* | Arpino found no control, but it could not look everywhere. For example, the app did not answer within 2 seconds, or Mission Control has moved its window. Open Quick Mode again, or press Return for the grid. |
| *Couldn't label the controls* | Open Quick Mode again, or press Return for the grid. |
| *Not enough room for labels* | Make the window larger, or press Return for the grid. |
| *Not enough room for areas* | The window is too small for 16 areas. The labels still work. |

The overlay offers Return for the grid and Tab for an area only if the window has room for them. In a very small window, use the display grid.

**Some controls have no label.** The labels that you see work. The others can be missing for these reasons:

- There is no free place for a label, or the window has more than 256 controls. Press Tab and choose an area.
- The app was too slow, or its page has thousands of elements in view. An area can help here too.
- The app does not tell everything, for example the place of a control. A new try does not change this, so use the grid.
- A popover reaches out of the window. Only its part over the window gets labels. For the rest of it, use the display grid.
- In Chrome, some pages draw the open list of a pop-up button themselves. The choices in it have no label. Choose one with the arrow keys and Return, or use the grid.
- Some pages draw a button of their own over a pop-up button, and the browser does not always tell it. Then Arpino cannot know if a click reaches the pop-up button. In Safari it has no label, and in Chrome Arpino refuses the click. Use the grid.

**Only the buttons of the window have a label.** The app does not describe its other controls. Tap Right Command for the grid.

**An app built on Chromium, such as Slack or Spotify,** can need more time. Open Quick Mode a second time. If this does not help, look in **Settings → General** if **Ask apps built on Chromium to show their controls** is on. That is the default. If it is on, use the grid.

**A part of a web page has no label, but a click on it does something.** Only a script on the page makes this part clickable, and the browser does not tell it. Use the grid.

**VS Code shows *Screen Reader Optimized*, and folding or the minimap is gone.** VS Code did not describe its window in time, and so Arpino asked for it. VS Code then expects a screen reader. In the settings of VS Code, set `editor.accessibilitySupport` to `off`. The labels continue to work.

## Arpino does not start

| The alert says | Do this |
| --- | --- |
| *Arpino 1.0.1 is already running*, or a different version | Only one copy can run. Quit the copy in the menu bar, and then choose **OK** to open the other one. |
| *Arpino is already running*, also with *It didn't answer* | The running copy did not come to the front. Open its menu with ⌃F8. If that does not work, quit Arpino in Activity Monitor, and open it again. |
| *Arpino is still quitting* | Wait a moment, and open Arpino again. |
| *Arpino couldn't start* | Restart the Mac, and open Arpino again. |

If **Getting Started** says that a different version was installed, you replaced Arpino while it was open. Quit Arpino, wait until the icon is gone, and open it again.

## Arpino does not quit

Arpino stays open while a mouse button may be held.

1. If you turned off the permission of Arpino, turn it on again.
2. Click one time with your mouse or trackpad.
3. Choose **Quit Arpino** again.
4. If Arpino still does not quit, open **Activity Monitor** and force Arpino to quit there. Then click one time with your mouse or trackpad again, because macOS can still hold the button.

If a change of your settings is not in the settings file, Arpino tells you before it quits, and gives the reason.

## The settings file has an error

The menu and the Settings window show the first error with its line. Choose **Show Settings File in Finder** in the menu to find the file. Until the file is right, the Settings window only shows your settings. If the message names a line and Arpino can write the file, you can import a different one there.

Arpino continues with the settings that it had before. If the file has the error when Arpino starts, Arpino uses the defaults. Pointer Actions then stays off until you correct the file or turn it on yourself. As soon as you correct the file, Arpino uses it again.

`Arpino check` prints up to 100 errors in Terminal, each with its line. See [Command line](configuration.md#command-line).

Some messages have no line, because they are about the whole file:

| The message says | Do this |
| --- | --- |
| *The settings file or its folder is a link, and there is nothing at its end* | Put the file or its folder back, or connect its disk. To start again with the defaults, remove the link. |
| *The settings file must be an ordinary file* | Something else has the name of the file, for example a folder. Move it away. |
| *The settings file is larger than 64 KB* | Make the file shorter, for example its comments. |
| *The settings file belongs to another user* | The file must belong to you or to the system. Make a copy of it, and put this copy in its place. |
| *Other users can change the settings file* | The message contains a command. Enter it in Terminal to take this permission away. |
| *An access control list lets other users change the settings file* | Here too, enter the command from the message in Terminal. |
| *macOS can't open or save the settings file* | The end of the message gives the reason. For *Permission denied*, change the permissions of the file or its folder. For *Operation not permitted*, turn on this folder for Arpino in **System Settings → Privacy & Security → Files & Folders**. For *No space left on device*, delete something from the disk. |

The rules for links and permissions are in [Dotfiles](configuration.md#dotfiles).

To go back to the defaults, move `config.json` out of `~/.config/arpino`. Arpino sees that at once.

## A change in Settings is not saved

The top of the Settings window says why. If a change got lost, the menu says it too, until you have read it in the window.

| The message says | Do this |
| --- | --- |
| *The settings file is read-only* | Arpino uses this file and cannot change it. Change its permissions. If another tool makes the file, for example Nix, change the settings there. |
| *Arpino can't write in the folder* | Arpino puts a new file in the place of the old one, so it must be able to write in this folder. Change the permissions of the folder. |
| *The settings file has changed, and your change doesn't fit it any more* | Another program has changed the same setting, and its value stays. The message names the setting. If this has happened to several changes, it names all of them, also an import. Look at the values, and make your change again if you still want it. |
| *Another program keeps changing the settings file* | Stop that program for a moment, for example a tool that keeps folders in step. Then make your change again. |
| *Arpino couldn't save your last change* | The file had a problem when you made the change. The problem is gone, but the change is not in the file. Make it again. |
| *The settings file has just changed, so nothing was imported* | Another program changed the file while you looked at the import. Import the file again to see what is different now. |
| *macOS can't open or save the settings file* | The end of the message gives the reason. See [the section before this one](#the-settings-file-has-an-error). Then make your change again. |

To see the file or its folder, click **Show in Finder** in **Settings → General**.

## Get help

Read [Support](../.github/SUPPORT.md). Give your Arpino version, which is the last line of the menu, and your macOS version.
