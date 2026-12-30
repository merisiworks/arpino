# Threat model

Arpino has two powers that need care: it sees key presses, and it can move and click the pointer. This document says what we protect, what we trust, and what remains a risk. It is a guide for reviewers and for careful users. It is not a promise that Arpino has no faults.

To report a problem, follow the [security policy](../.github/SECURITY.md).

## What we protect

- **Your typing.** No key, name or picture may go to a file, to the log or to the network.
- **Your pointer.** Only your own key press may cause a click, a drag or a scroll.
- **A held button.** If Arpino presses a mouse button, it must also release it.
- **Your settings.** Nobody else may change them through Arpino.

## What we trust

Arpino runs with your user account. It trusts macOS, and it trusts you. It cannot protect you from another program that already runs with your account and has the same permissions, or from a changed copy of macOS.

Arpino does **not** trust:

- what other apps say about their windows and controls
- the contents of a settings file
- its own earlier answers, when time has passed

## The permission

Arpino needs one permission from macOS. In macOS 27.3, its page has the name **System & App Protection Override**. In macOS 27.2, it is **Device Control and Data Access**. macOS warns that an app with this permission can “use your Mac and apps, and change any setting” and “see everything you type”. The warning is correct, and macOS has no smaller permission that is sufficient. Arpino uses the permission for three things:

| macOS makes this possible | Arpino does this |
| --- | --- |
| Read every key press | It compares each key with its own keys. See [Key presses](#key-presses). |
| Read every window and app | It reads the kind, position and state of the controls in the front window. See [Reading other apps](#reading-other-apps). |
| Control the Mac and its apps | It moves the pointer, clicks, drags and scrolls when you press a key for it. See [Clicks, drags and scrolls](#clicks-drags-and-scrolls). |

[A test](../Tests/ArpinoMacTests/SourceRulesTests.swift) reads the source code for each promise of this kind. It fails if one more file begins to use the macOS calls behind it.

## Key presses

One listener, called an event tap, hears your keys, mouse buttons and scrolling. Two others run only for a short time, get only movements of the pointer, and cannot change them.

One of these two follows your mouse, but only while Arpino moves an item in a drag.

The other one runs for some milliseconds at a time, and never for longer than half a second. With it, Arpino makes sure that one of its own movements has passed the listeners of all other programs. The app itself confirms nothing. Arpino does this before a click on a control or in a window. It also does this when a step of a click or a drag does not arrive in time. Read [A button that stays down](#a-button-that-stays-down).

- While no mode is open, Arpino looks for its opening keys and the keys for Pause. All other keys go to your apps unchanged. Arpino also notes when your app got its last key, because a page can still move after it. It forgets which key that was when you release it.
- While the grid or Quick Mode is open, each key that types a character stays with Arpino. Thus a wrong letter does not reach your document. This ends when the click that closes the mode has put its button down. A key with Control, Option or Command goes to the app if it has no job in the mode. With Option, it can type a character there.
- Free Mode keeps only the keys that it uses. But while you carry an item with the drag key, all keys stay with Arpino. Only the keys and some shortcuts of macOS, an arrow key with Control, Option or Command, and the keys for Pause still work.
- Arpino never writes a key to a file or to the log. Of the keys that go to your apps, it remembers only those that are down. What you type for an open mode, such as the text of a search, stays in memory until it has counted or the mode closes. In the macOS log, Arpino writes only its own status, for example “paused” or “ready”.
- Arpino marks its own pointer events so that it does not react to them. This mark prevents loops. It does not prove who made an event.
- Arpino cannot tell a physical key press from one that a remapping tool or another app makes. A program that can make key presses can therefore operate Arpino. macOS asks for permission before a program can do that.

### While macOS protects typing

An app can ask macOS to protect its typing, for example in a password field, or with Secure Keyboard Entry in Terminal. macOS then hides keys from all apps, and:

- no mode opens
- an open mode closes within about one tenth of a second, or with the next key that still comes to Arpino
- Arpino does not ask any app for the name of a control or the number of a slider

The names that Arpino has at that moment go with the mode. macOS does not announce this state, so Arpino checks it each time it matters. A short time can pass between a check and the next step.

## Reading other apps

To find controls, Arpino asks macOS about the elements in the front window: their kind, position and state, and what others can do with them. It also asks if this window is in full screen. Of the windows on the screen, it reads the app, the position, the level and the number from macOS, and never a title. While Quick Mode or the window grid is open, it does this four times a second, because Mission Control can move the windows.

- **One app.** Arpino finds and clicks controls only in windows of the app in front. macOS tells to which app a window belongs. A popover of a different app gets no label, even if it covers a part of the front window. An exact spot of the display grid is a place and not a control. A click there goes to what lies at this place, in any app.
- **Names.** Only Quick Mode reads names. When it puts labels on the controls, it reads the title and the description of buttons, checkboxes, radio buttons, links, pop-up buttons and menu buttons. Then you can search for them at once. Such a name can contain what a person wrote, for example the subject of a message. Arpino does not ask for the text in a field.
- **How long it keeps names.** Arpino keeps the names in memory while Quick Mode is open, and then drops them. If you take a control to Free Mode with M, Arpino keeps its name for the check before the first click there. It drops the name 0.3 seconds after Free Mode shows, or earlier. A click or a pick-up that has begun by then keeps the name of its control until it has ended.
- **Password fields.** A password field gets a label like every other field. Arpino reads only its kind, position and state.
- **Sliders.** If an app does not tell where the knob of a slider is, Arpino reads the number of the slider and its two limits. It uses them only to find the knob. It asks for the value of no other control.
- **Links in a text.** Such a link can go over two lines. To find its place, Arpino asks how many letters the text has, and where some of them are. It does not ask which letters they are.
- **Late answers.** An element can become a different one while a question is on its way, for example a text field in the place of a slider. So each question for a name or a number also asks for the kind of the element. If this is not the right kind any more, Arpino drops the answer without a look at it.
- **Styles.** In an app that is built on Chromium, Arpino also reads the names of the styles of groups, for example `clickable-icon`. Some apps show only there that a group is a button. In a browser, Arpino reads only the styles of a slider, to find out if the group around it is a video player.
- **Changes.** Arpino changes one thing in other apps. If an app that is built on Chromium does not describe its controls by itself, Arpino asks it to do so. You can turn this off.
- **Wrong data.** An app can report a control that is not there, or a wrong position. So Arpino asks again before the pointer goes to the control: it must still be the same one, at the same place, and it must still take clicks. Some apps call a link in a text or the entries of a list disabled, although they take clicks. Arpino clicks those too. Immediately before the button goes down, Arpino asks what gets a click at this point. If that is not the control, for example because a window covers it, Arpino does not click. By then, the control can have another name or another size, because some controls change under the pointer. But the point of the click must still be in it. An app that gives a wrong answer to this last question can still get a click that you did not mean.

## Clicks, drags and scrolls

All pointer output goes through one component. It moves the pointer, presses a button or scrolls only if all of these are true:

1. **Pointer Actions** is on.
2. The permission is still valid.
3. The open mode and the displays are the same as when you pressed the key.
4. The key press is new. A key that you pressed before the mode opened does not count, and a key that repeats never clicks.
5. A press, and each step of a drag, reaches its target. For a control, the app has just said that a click there reaches it. For another spot in the window grid, macOS has just said that the front window is on top there, and nothing that opened later. A movement alone does nothing at its goal, so it needs less: a control must still be the same one, at the same place.
6. macOS does not protect typing at that moment.

If Arpino cannot confirm one of these, it does nothing. None of them holds back the release of a button. But macOS takes a release only while Arpino has the permission.

When the button of a click is down, the target does not matter any more, because a click often changes its own target. So the second press of a double-click follows too, with two exceptions. The mode can end before it, for example through Escape, your mouse, Command-Tab, Pause, protected typing or a fault. Or the press would come too late, so that macOS would take it for a new click.

**Pointer Actions** is off after the first installation. When you turn it on, Arpino remembers your choice, also for later launches. Sleep, a lock or a fault does not change it. After such a stop, no mode opens until macOS shows that every button is up.

### A button that stays down

A press without a release is the worst fault that a pointer tool can have. Arpino keeps a record of each button that it presses. It releases the button when the mode ends, when you press Escape, when you pause Arpino, when the Mac sleeps, and when you quit. `killall Arpino` is a normal quit too. If the permission ends while a button is down, macOS can refuse the release. The menu then says so, and Arpino releases the button when the permission is back. A separate timer watches the main thread. If that thread does not answer for one second while a mode is open, the timer acts. It ends the mode, lets all keys through and releases the button.

A release is a request to macOS, so Arpino makes sure that it had an effect. macOS has a table of the mouse buttons. Usually, this table shows the button as down and then as up within a few milliseconds, and the release counts.

If it does not, the Mac is busy, or another program has held up or taken the press or the release. The table cannot tell which. So Arpino sends a marker behind the release. This is one more movement to the place where the pointer is. If the pointer is still on its way, the marker goes to the place of the release. Its second listener waits for this marker behind the listeners of all other programs. macOS keeps the order of the events. When the marker comes, no event is on its way any more, and the table is right. If the marker does not come within half a second, the button counts as down.

Arpino then releases the button again, but at most three times, because it must not send releases without end. No mode opens until the button is up, and the Arpino menu tells you what to do. Its command **Release Mouse Button & Pause** starts three more tries, as often as you want. As long as Arpino listens to the keys, Escape and the opening keys do the same.

## Pictures of the screen

One optional feature reads the screen: the **loupe**. It is off by default, and it needs a second permission, Screen Recording. macOS asks for it only after you click **Allow Screen Recording…** in Settings. A settings file or an import cannot cause this question. When the loupe opens for the first time, macOS asks one more time.

- A picture shows only the square that you chose and a small area around it. Arpino leaves out its overlay and the pointer.
- Arpino takes pictures only while the display grid is on the screen and a square is chosen. When the grid closes, Arpino discards the last picture.
- While the loupe is on the screen, Arpino takes at most about three pictures in a second. The loupe closes after 30 seconds.
- A picture stays in memory, and the next one replaces it. Arpino never writes a picture to disk, logs it or sends it.
- While macOS protects typing, or while the screen is locked, Arpino takes no picture.

## The settings file

- The settings file must be a regular file of at most 64 KB that belongs to you or to root, and that others cannot write. Arpino follows links, because many people keep this file with their dotfiles.
- A file that you import can belong to a different user. Arpino reads it one time, checks every value and shows you what changes. Nothing counts before you click **Import**.
- Every key and value has a rule. Arpino refuses the whole file if one of them is wrong, and it continues with the last good settings.
- The file cannot turn on Pointer Actions or grant a permission.
- An export goes only to the file that you choose in the macOS dialog. If that file exists, macOS asks you before Arpino replaces it.
- When Arpino saves, it writes a new file and replaces the old one in one step. Immediately before that, it reads the old file again. If another program has changed it, Arpino makes its change in the new text. The new file gets the permissions and the access control list of the old one.
- Only you can write the first settings file and the copies that Arpino makes. If their folder adds an access control list that lets others write, Arpino removes this list.
- Before an import replaces your settings file, Arpino keeps a copy of the old one next to it, as `config.json.before-import`. If `config.json` is a link, the copy is next to the link. If this name is already in use for a different text, Arpino adds the number 2 to it, then 3, and so on. It stops at the first name that is free, or at a copy that has the same text already. If Arpino cannot make a copy, it does not import. Arpino never deletes such a copy.

The file contains no programs or commands. Arpino runs no scripts and no other programs, with one exception. When you start its program file in Terminal, it uses the macOS command `open` to start itself as an app.

## The network

Arpino has no network code. It sends no data, needs no account and does not look for updates. Its links open System Settings, or the user guide in your browser.

## Building and releasing

- The app has no package dependencies. [THIRD_PARTY_LICENSES.md](../THIRD_PARTY_LICENSES.md) lists the parts that come from other projects.
- A script builds each release from a fresh copy of a commit in `main`, after all tests pass. It then unpacks the download again and checks the identity, the signature and the contents of the app. [Releasing](releasing.md) describes the steps.

## What remains a risk

- Two controls can look the same and have the same description. Arpino cannot always tell them apart.
- A window can change in the short time between the last check and the click.
- The permission is large. A serious fault in Arpino would have the same power.
- If Arpino crashes while it holds a button, or if you force it to quit then, nothing releases that button. Click one time with your mouse or trackpad.
- Another program with the same permission can read keys and post clicks without Arpino.
- Nobody outside the project has done a security audit.
