# How Arpino works

The Mac app uses Swift and macOS frameworks. The [Arch Linux port](../platforms/linux/PLAN.md) builds the same ArpinoCore with native Wayland, KWin and Linux input adapters. This page describes the Mac app. It has no package dependencies and no network code.

- [The parts](#the-parts)
- [From a key to a click](#from-a-key-to-a-click)
- [The rules that keep input safe](#the-rules-that-keep-input-safe)
- [How it finds controls](#how-it-finds-controls)
- [The overlay](#the-overlay)
- [Settings](#settings)
- [Threads](#threads)
- [Why it is built this way](#why-it-is-built-this-way)
- [Words in the code](#words-in-the-code)

## The parts

| Folder | Contents |
| --- | --- |
| [`Sources/ArpinoCore`](../Sources/ArpinoCore) | The decisions: what each key means, where the point goes, if an action is safe, and how the settings file is read. |
| [`Sources/ArpinoMac`](../Sources/ArpinoMac) | All contact with macOS: the keyboard, the pointer, Accessibility, the overlay, the menu and the Settings window. |
| [`Sources/Arpino`](../Sources/Arpino) | The program. [`AppDelegate`](../Sources/Arpino/AppDelegate.swift) makes the parts and connects them. |
| [`Resources`](../Resources) | The icon and the `Info.plist` of the app. [`scripts/bundle.sh`](../scripts/bundle.sh) puts Arpino.app together. |
| [`Tests`](../Tests) | One test target for `ArpinoCore` and one for `ArpinoMac`. |
| [`tutorial`](../tutorial) | The web tutorial and the pictures of the README. The app does not use it. |

`ArpinoCore` uses only Foundation. CI also builds and tests it on Linux, so macOS code cannot get into it by accident.

## From a key to a click

```mermaid
flowchart LR
    key([A key]) --> tap["MacActivationTap<br>(keyboard tap)"]
    tap --> kernel{SafetyKernel}
    kernel -- "not for Arpino" --> app([Your app])
    kernel -- "for Arpino" --> runtime["AppRuntime<br>(the open mode)"]
    runtime --> overlay["LiveOverlayPresenter<br>(the overlay)"]
    runtime -- "one request" --> gate{SafetyKernel}
    gate --> output[MacPointerEffectOutput]
    output --> system([macOS])
```

1. **The tap.** [`MacActivationTap`](../Sources/ArpinoMac/Input/MacActivationTap.swift) is a Core Graphics event tap for the login session. It has its own thread. [`MacInputEventAdapter`](../Sources/ArpinoMac/Input/MacInputEventAdapter.swift) changes each event into a `KeyEvent`, which contains the position of the key and not the character.
2. **The decision.** [`SafetyKernel`](../Sources/ArpinoCore/Safety) decides during the callback if the key goes to your app or stops here. While no mode is open, it stops only the shortcuts of Arpino, and the rest of a key press that a mode has used. A tap on a modifier key always goes to your app too.
3. **The mode.** [`AppRuntime`](../Sources/ArpinoCore/Runtime) owns the open mode. Three small types follow the keys of each mode: [`GridEngine`](../Sources/ArpinoCore/Grid/GridEngine.swift) for the grid, [`QuickModeTypingState`](../Sources/ArpinoCore/Targeting/QuickModeTyping.swift) for the labels of Quick Mode, and [`FreeModeHeldKeys`](../Sources/ArpinoCore/FreeMode/FreeModeHeldKeys.swift) for Free Mode. They are plain values that know no clock and no thread. Only two things come from outside. One is the keyboard layout in use, which [`KeyLegends`](../Sources/ArpinoCore/Keys/KeyLegend.swift) keeps for the whole app. The other one is for the search by name: before each use of a name, whether macOS protects typing.
4. **The overlay.** The runtime sends a complete description of each frame to the [overlay](#the-overlay). A click key decides at its press what it clicks. It takes the control that is outlined on the screen at that moment, or else the exact spot of the keys that you typed. After Tab, it takes the next control, and the click waits until that one is outlined. A label of Quick Mode counts only after it was on the screen. A button key of Free Mode acts where the pointer was at its press, and Return where it was at its release. If a key before it still moves the pointer, both mean the end of that movement.
5. **The action.** The runtime makes one `PointerEffectRequest`, for example with the point, the button and the number of clicks. For a drag, it makes one `PointerDragRequest` for each step. `SafetyKernel` examines each request again and gives it to [`MacPointerEffectOutput`](../Sources/ArpinoMac/Pointer/MacPointerEffectOutput.swift).
6. **The arrival.** macOS does not report that an event arrived. An app can change what is at a place when the pointer comes there. So before a click on a control or in a window, [`MacEventListener`](../Sources/ArpinoMac/Pointer/MacEventListener.swift) waits for the movement to that place. It listens behind the event taps of all other programs. If the movement does not come within half a second, Arpino clicks nothing. For a button, macOS shows whether the apps got it as down. [`MacPointerArrivals`](../Sources/ArpinoMac/Pointer/MacPointerArrivals.swift) reads that after each press and each release. If the button does not come up within 50 milliseconds, Arpino sends a marker behind the release, and the same listener waits for it. macOS keeps the order, so once the marker comes, nothing is on its way any more.
7. **The next key.** The keys of the grid count in the order of your typing, however fast you type. An ordinary click does not wait for a search. It takes what is marked at that moment, so a fast click can take the exact spot where a slower one takes a control. Only after Tab, the click waits for the control. While a click is on its way, these rules hold:

   - If the mode stays open, as in Continuous Grid, the runtime keeps the next keys and uses them after the click.
   - If the click closes the mode, the keys that the mode keeps do nothing until the button goes down. From that moment on, they go to your app, and only Escape and the shortcuts of Arpino still count.
   - As long as the key of the click is down, Delete takes back this key and everything that you typed after it. What came before it stays. The arrow keys still move the spot. M, G and the opening keys of Arpino also count in this time: they open their mode after the click.
   - Escape always counts at once.
8. **Your own mouse.** [`MacMouseWatch`](../Sources/ArpinoMac/Pointer/MacMouseWatch.swift) follows the movement of your mouse, but only while Arpino moves an item. If you move the mouse then, the drag ends, Arpino releases the button, and a note says why.
9. **The steps of a drag.** Some apps put the pointer back after each step, for example at a knob or in a 3D view. Such an app reads only how far each step goes. So each step of a movement key begins where the pointer is now. The same is true for an arrow key while a button key holds the item. After the drag key, the arrow keys and the grid name fixed places, and each step begins where the one before it ended. The button comes up where the pointer is. While another program holds up the steps, macOS can show an earlier place. So within half a second after the last step, the release waits until that step has arrived.

## The rules that keep input safe

A tool that can stop keys and press buttons can also lock a person out. These rules are more important than each feature, and most of the tests protect them.

- **When in doubt, keys go to your app.** Each failure ends the mode and lets all keys through. The code calls this "fail open".
- **Pause works in every state**, except while Arpino starts or quits, and while the Settings window records a key. While the tap runs, it takes the shortcut for Pause before it asks the mode. While the tap is stopped, the same shortcut is a hot key that macOS reserves for Arpino. [`PauseKeys`](../Sources/ArpinoMac/Input/PauseKeys.swift) does both. If you press it again before the first press has had its effect, the second press does nothing. So it never takes your Pause back.
- **One place decides.** Only `SafetyKernel` lets a key or a pointer action through. It has one file for each of its subjects. The runtime sees only its interface, [`SafetyKernelControlling`](../Sources/ArpinoCore/Safety/SafetyKernelControlling.swift).
- **One place posts events.** Each pointer event goes through `MacPointerEffectOutput`, and one line of code in [`MacPointerPoster`](../Sources/ArpinoMac/Pointer/MacPointerPoster.swift) posts it. Each press carries the place that was decided for it. If you move the mouse at that moment, the click does not move. Arpino never creates keyboard events.
- **A test guards these rules.** [`SourceRulesTests`](../Tests/ArpinoMacTests/SourceRulesTests.swift) lists the files that may post an event, name the kernel, ask for a permission or read a different app. It fails if one more file does so.
- **Each press has an owner.** The kernel records each button that it pressed. It releases that button also when the mode ends early. Arpino is not ready again until macOS shows the button as up.
- **A watchdog.** While a mode is open, the main thread must answer at least one time each second. If it does not, [`MacRuntimeSafetyWatchdog`](../Sources/ArpinoMac/Safety/MacRuntimeSafetyWatchdog.swift) ends the mode from its own thread.
- **Password fields.** macOS tells whether an app protects its typing, but only if somebody asks. No mode opens then. While a mode is open, Arpino asks every 100 milliseconds and with each key. If protection has started, the mode closes, and the names of the controls go with it.
- **Held keys are real.** Continuous movement asks macOS if the key is still down. Thus a lost key-up event cannot make the pointer move without end. macOS cannot tell this for a key that a different program sends. Such a key counts for ten seconds after its last repeat, or after the last key that did something in the open mode.
- **Old results do nothing.** Each change of the permission or of a display ends the mode and increases a counter. A result with an old counter cannot move the pointer or show a frame. A click that still waits also ends when the person scrolls, when the app in front gets a key, or when another app comes forward.

The [threat model](threat-model.md) says what Arpino protects, what it trusts, and what remains a risk.

## How it finds controls

Quick Mode and Guided selection read the Accessibility tree of the window in front. The code is in [`Accessibility`](../Sources/ArpinoMac/Accessibility), [`Windows`](../Sources/ArpinoMac/Windows) and [`Targeting`](../Sources/ArpinoMac/Targeting).

- **The window in front.** macOS tells which app gets the keys, and this app tells its window. Thus Quick Mode also works in sheets, popovers and open menus, in Spotlight, and in the panel of a launcher. The app also reports when this window changes. Quick Mode and the window grid then open again in the window that is in front by then. In full screen, Chrome shows its tabs and its address field above the window. They belong to it all the same.
- **A window at its place.** An app tells the last frame of its window at once. But macOS can still show the window on its way there. A new popover grows for 0.4 seconds, and a window that leaves full screen needs 0.7 seconds. So Arpino waits until macOS lists the window at this place, but at most one second. Mission Control moves the windows without a message to any app. So while Quick Mode or the window grid is open, Arpino looks at this list four times a second.
- **A popover without the keys.** A popover with nothing but buttons does not get the keys. Its app goes on naming the window behind it. Not every app lists such a popover as a part of this window. So Arpino asks macOS which windows of the app lie over the front window. The controls in a popover there get labels too. If it reaches out of the front window, only its part over the window gets labels, and the overlay says that something is missing. A popover of a different app gets none, even if it covers a part of that window. If nobody can tell what one of these windows is, a control can be missing, and the overlay says so. A window beside the chosen square or area does not matter.
- **No list of apps.** Arpino decides by role, action and state, never by the name of an app. An app that describes its controls correctly works.
- **One item, one label.** Rows, cells, pictures and texts are mostly only content. One of them is an item, with one label, if its app can press, open or select it. AppKit calls all entries of a collection disabled, for example the results in Spotlight, although they take clicks. Arpino knows them by their place in the list. The controls in an item have labels of their own. In a web page, the only link in an item stands for the item. A click on a disabled control in an item does nothing. So the click on the item goes beside that control. If the disabled control fills the item, no click reaches the item, and it gets no label.
- **Links in a text.** SwiftUI calls a link in a text disabled, although it takes clicks. Arpino gives it a label all the same. If such a link goes over two lines, its frame also contains other words. Then Arpino asks the app where the letters of the text are. The click goes to the first one in the last line of the link. It asks again immediately before the click, because the text can have moved. It does not ask for the text itself. If the app does not tell where the letters are, such a link gets no label. The click on a button or a row around the text goes beside the link.
- **Sliders.** Each place on a slider is a different value, so a click in its middle would change it. Arpino clicks the knob: there, a click changes nothing, and a drag begins. Most apps describe the knob. For the others, such as Firefox, Arpino calculates its place from the number of the slider and from the lowest and the highest number. Chrome does not tell these two, and nobody tells at which end a vertical slider begins, so there the label stands in the middle. Immediately before the click, the knob must still be under the pointer.
- **Web pages.** A page can have a hundred thousand elements. Arpino asks the browser for everything in view, with the same single question that a screen reader asks. If it gets no answer, it goes through the page from element to element. In a page, the controls get labels. So do the options of a list box, the rows of a tree, and the rows and cells that can have the keyboard. If only a script makes something clickable, it gets no label, because browsers do not tell this reliably.
- **What is on top.** A frame does not tell what covers a control. Arpino asks macOS what lies at the point of the click, also if it belongs to a different app.
- **What is on top in Chromium.** Chromium needs 25 milliseconds for such an answer. There, [`ChromiumCover`](../Sources/ArpinoMac/Targeting/ChromiumCover.swift) compares the frames first, and asks only about the controls in doubt. One answer is often enough to know that an open menu lies over the page behind it. In a long list, three rows show whether a click on a row goes to the link in its middle. Chromium gives no answer at the text of an option or a menu item, so Arpino asks at the edge of such a control. If a page draws the open list of a pop-up button itself, Chromium gives no answer in all of it. So neither its choices nor the controls below it have labels. After 0.4 seconds, most controls that are still in doubt get a label too, because the last look comes before each click.
- **A page at rest.** A page can still move after a key, a step of the mouse wheel or a swipe. [`PageMotion`](../Sources/ArpinoMac/Input/PageMotion.swift) notes these events, and a search begins 0.35 seconds after the last one. If such an event comes while Quick Mode shows its labels, the search begins again.
- **Names.** Quick Mode reads the names of buttons and links in the same search, so that you can search for them at once. All names together take at most 0.25 seconds. If an app is slower, its labels do not wait for them. If a name or a control is missing, a part of a name selects nothing. After a second slash, even the whole name selects nothing then, because a macro does not look at the screen. If a card has no label because a button in it seems to take the click, the search still knows the name of the card.
- **Limits.** A search takes at most 2 seconds, and Quick Mode has at most 256 labels. If something is missing, the overlay says so. This also counts for a control that does not tell its place, because nobody knows whether it is in view. The controls that the search has found keep their labels. Two other waits can come before the search, and each has its own limit of 2 seconds: until the front window is known, and until the page stands still. While a window goes into full screen, something else covers all of its controls for about half a second. Then Arpino searches again until one second has passed.
- **Apps built on Chromium.** Current Electron apps, such as VS Code, describe their page a moment after the first question. If the page does not come within one second, Arpino sets the documented attribute `AXManualAccessibility`. It does not do this at once, because VS Code then expects a screen reader and turns off folding and the minimap. If the page does not come at all, the searches of the next minute do not wait, and set the attribute at once. Apps with the Chromium Embedded Framework, such as Spotify, always need a request, and know only `AXEnhancedUserInterface`, which VoiceOver sets too. This request is the only write into a different app, and you can turn it off.
- **Buttons without a role.** Some of these apps describe their buttons as plain groups. Arpino then looks at the names of the styles of a group. The group counts as a button if one of them contains `clickable` or `tappable`, or `button` for a group without text. Obsidian needs this rule for its icons, tabs and files.
- **A last look.** [`ControlLook`](../Sources/ArpinoMac/Targeting/ControlLook.swift) asks about this one control again, two times. Before the pointer goes there, it must still be the same control at the same place. Before the button goes down, a click at this point must reach it. The second question comes after the pointer has arrived, because a page can show a menu or a button only then. It is about the exact point of the click. If an answer is no, there is no click. Nobody can tell when an app has drawn everything that follows from the movement. So something that appears after the last answer can still get the click, as with a mouse.
- **A last look in Chromium.** Chromium answers at once with an old result or a guess, and the page looks after that. So [`ChromiumNews`](../Sources/ArpinoMac/Targeting/ChromiumNews.swift) asks beside the control first, and then at the control. If Chromium names at the point what lies beside the control, and after that the control, the page has really looked there. [`ChromiumAnswers`](../Sources/ArpinoMac/Targeting/ChromiumAnswers.swift) makes sure of this. It keeps all questions and all names. The page answers in the order of the questions, and at a place beside the control it always finds the same. So only some explanations fit all names, and there is a click only if each of them has the control on top. Something that was not there when the labels came covers the control at once, because nobody knows what it is. A different control in this one covers it too, for example a button that comes up in a row under the pointer.
- **A place beside a control in Chromium.** [`PlaceBeside`](../Sources/ArpinoMac/Targeting/PlaceBeside.swift) finds places where only things lie that are also at the point of the click, for example the toolbar around a button. The page can find the control itself there too: in the label of a checkbox, or in an invisible part that makes a link as large as a card. The description of the page does not show such parts. So Arpino begins at the edges of the page. If the page lies in a different page, all places are in the inner one, because the outer page answers earlier. If the outer page names something, that lies over the inner page, and there is no click.
- **What a page in Chromium does not describe.** A page can keep a layer out of its description, for example the shadow behind a dialog. At such a layer, Chromium names something around the control. That counts as covered. A page also names itself where it does not know what is there. An example is the space between a picture and a word in a link. So Arpino then asks in the control, 12 points to the left and to the right. A layer is rarely so narrow.
- **What can stand for a control.** Sometimes Chromium names something around a control, although a click reaches the control. Arpino knows six such cases, and everything else counts as covered. A date field and the text editor of VS Code are two of them. Beside the text of its options, Chromium names a *list box* such as `<select size="5">` as a whole. A list counts as one if the keyboard can reach it and its options, and if the list itself takes clicks. A group counts as a *player* if the keyboard can reach it, and if the slider for the time is right in it. A slider of the page itself mostly has a style, and this one has none. A *label* stands for its checkbox or radio button, because a page can draw the box as a picture in the label. A toolbar, a set of choices or a group with a second checkbox or radio button is no label. Some pages draw their own button over a *pop-up button* and keep it out of the description. Amazon does so for the order of its results. So the group around both stands for the pop-up button if nothing else is in it, and if it is hardly larger. After a click, the page's own button has the keyboard. Then Safari and Chrome describe it, and it stands for the pop-up button too. The rules for labels and pop-up buttons apply in all browsers.
- **A slow page in Chromium.** A busy page can hold an answer back. So the age of an answer counts from the first question that it can belong to. Some pages keep each answer until the next question while they load. If nothing new has come from beside a control, Arpino asks at the point once more, before it asks at other places in the control. When the button goes down, no answer about what is on top may be older than 0.15 seconds. If an answer comes too late, Arpino asks again, for at most half a second. If a page is always too slow for that, there is no click. For some controls, no place beside them helps: a text field that fills its page, a button between others that touch it, or a button in the title bar of VS Code. Then nothing shows how fast the page answers. So Arpino waits 0.125 seconds for something else on top, and compares the frames. The frames do not show that something old has come up, for example a menu that was transparent before. If the page needs longer than 0.125 seconds to tell that, the menu gets the click.
- **Text that hides a hit in Chromium.** Chromium tells no hit on the text of a menu item, an option, a tab or a checkbox. So [`ChromiumLastLook`](../Sources/ArpinoMac/Targeting/ChromiumLastLook.swift) asks beside the text of such a control: at its edges, and then at its corners and in the nearest buttons and links of the page. After such a hit, it waits 25 milliseconds for something else at the point. The text of a menu that has just opened can hide the hit too, or the page has not told that hit yet. So Arpino also reads what is in view once more, and nothing new may lie at the point. Only a new part of the control itself does not matter. If the page does not tell everything, there is no click. A different control can also have been below this one, for example in a transparent menu. Then the page must first name this control now, at a place that both share. This is not necessary if the page tells the text at the point itself, as in most cells of a table.
- **Beside a small control in Chromium.** Something smaller can lie below the middle of a control that hides its hits, for example a checkbox below a menu item. Nobody can then tell which of the two gets the click. So the click goes beside the smaller one, but only if there is a free place at most 30 points away. On a slider and on a number field, the click stays where it is, because each place there means something different.
- **A spot without a control.** In the window grid, a click can go to a spot where Arpino knows no control. Then macOS must say that the front window is on top at this spot. Arpino notes the number of this window when the grid opens, because a different window can get the same frame later. A drag asks this before each step. Arpino refuses a window that opened after the grid, such as a popover, because you have perhaps not seen it.

## The overlay

The overlay is one transparent AppKit panel. It ignores the mouse and cannot become the key window, so your app keeps its focus and its selection. A frame goes this way:

1. The core makes an [`OverlayFrame`](../Sources/ArpinoCore/Overlay/OverlayFrame.swift). It says what is on the screen: the visible part of the grid, the marks, the labels, the words and the colors. It does not say how to draw them.
2. [`LiveOverlayPresenter`](../Sources/ArpinoMac/Overlay/LiveOverlayPresenter.swift) takes it to the main thread. If a newer frame has come in the meantime, the older one is dropped.
3. [`OverlayDrawing`](../Sources/ArpinoMac/Overlay/OverlayDrawing.swift) draws each frame from the beginning, as a new tree of Core Animation layers. Thus no old mark can stay on the screen by mistake.
4. The presenter reports to the core that the frame is on the screen.

Colors and motion come from the settings. With Reduce Motion, Increase Contrast or Reduce Transparency, the setting of macOS has priority.

The loupe is an option. While a square is chosen, [`OverlayLoupe`](../Sources/ArpinoMac/Overlay/OverlayLoupe.swift) takes small pictures of it, which needs the Screen Recording permission.

## Settings

There is one file, `config.json`, and one table with the name, the rule and the default of each setting: [`SettingsRules.swift`](../Sources/ArpinoCore/Settings/SettingsRules.swift). The check of a file, the [JSON Schema](config.schema.json) and the printed defaults come from this table. The [configuration page](configuration.md) explains each key.

- The settings are the text of the file. A change in the Settings window replaces only the text of the values that it sets. Comments and order stay. The layout stays too, except for an object on one line that gets a new key. If this object is the whole file, or if the line gets too long, each key gets a line of its own.
- Arpino accepts a file completely or not at all. If a file has an error, Arpino keeps the settings that it uses.
- A change in the Settings window does not wait for the file. It counts first, and then goes to the file on a queue. Each write reads the file first, and makes only this step there, setting by setting. So a change in your editor at the same moment stays too. If both change the same setting, Arpino refuses its own change and tells you.
- The Settings window also protects a change that has only begun. Each text field, slider, color and key recorder remembers the value that it started from. If the file has another value at the end, that one stays. When two keys change places, this counts for both.
- A write puts a new file in the place of the old one in one step. Links, permissions and access control lists stay.
- Arpino watches the file and its folder with FSEvents. FSEvents does not report a link with a new goal. So Arpino also watches each folder that has a link on the way to the file. If macOS cannot watch one of these places, Arpino looks at the file every 10 seconds.
- If a mode is open, new settings count when it closes.
- The Settings window has no copy of the settings. [`SettingsRow`](../Sources/ArpinoMac/Settings/SettingsRow.swift) names each setting for the panes, for Undo and for the list of an import. Each change is one step of Undo, but only if it has changed the file.

Two choices belong to this Mac and not to the file. Pointer Actions is in the preferences of the app, and macOS keeps the login item. Three notes are in the preferences too: that Getting Started has opened by itself, that the person has finished it, and that Arpino has asked macOS for the permission. macOS also keeps the place of the Settings window there.

## Threads

| Thread or queue | Work |
| --- | --- |
| Keyboard tap | Reads each key and gets the decision of the kernel. It never waits for the main thread. |
| Main thread | Draws the overlay, the menu and the windows of Arpino. |
| Timers | Move the pointer in Free Mode, and end what takes too long. |
| Pointer queues | One posts pointer events, one releases buttons, and one delivers results. |
| Watchdog | Examines the main thread, and ends a mode when that thread does not answer. |
| Login session | Notices sleep, a screen lock and a change of user. |
| Permission and secure typing | Two queues. They notice when the permission goes, or when an app protects its typing, and close the mode. |
| Front window | Asks which window gets the keys. |
| Search | Reads the controls of that window. A slow app cannot stop the keyboard. |
| Settings | Reads and writes the settings file. |

`SafetyKernel` and `AppRuntime` each protect their state with one lock. A function with a name that ends in `Locked` expects that the caller has it.

When no mode is open, the timers go slow or stop. Arpino then wakes your Mac about two times a second, mainly to make sure that it still has its permission. During that time, macOS reports only keys, mouse buttons and the scroll wheel to Arpino, and no movements of the mouse.

## Why it is built this way

**Swift, AppKit and Core Animation.** The keyboard tap, the pointer events and the overlay must be native code. A web shell would add a second process, more memory and more delay, and it would remove none of that native code.

**A core without macOS.** The difficult part is the sequence of events: a key that goes up late, a display that disappears, a permission that ends during a drag. Without macOS calls, a test can make each sequence and repeat it in milliseconds.

**A session event tap.** Arpino sees the keys after your keyboard firmware, Karabiner-Elements and remote control software. It does not decide if a key is "real". Thus layers, tap-hold keys and macros can open it.

**Positions, not characters.** A key is a position on the keyboard. Labels come from the active layout. Thus the grid has the same shape on QWERTY, AZERTY and Dvorak.

**Strict settings.** An unknown key is an error. A tolerant file would hide a spelling mistake, and you would look for the reason in the wrong place.

**Clicks are a separate switch.** You can open the grid and look at it before you let Arpino use the mouse buttons. Arpino remembers the choice.

**A package, not an Xcode project.** Swift's own build tool makes the app in about one minute, and Apple's command line tools are enough. Each file that the build uses is a text file or a picture that you can read in the repository.

**No network.** An app with this permission must be easy to trust. Thus Arpino has no account, no analytics and no automatic updates. The changelog tells you what is new.

## Words in the code

| Word | Meaning |
| --- | --- |
| Session | One open mode, from the shortcut to its end. |
| Kernel | `SafetyKernel`, which decides about each key and each pointer action. |
| Effect | A click, a move or a scroll, as one request to the kernel. |
| Drag | A press, some moves and a release. Each of them is a request of its own. |
| Lease | It ties a session to the settings, displays and permissions of the moment when it opened. If one of them changes, the session can do nothing more. |
| Owner | The effect or the drag that a held button belongs to. Only its owner can release it, or the kernel when the mode ends. |
| Generation | A counter that makes old results invalid. |
| Frame | The complete description of what the overlay shows. |
| Follow-up | What a change of the runtime leaves to do when its lock is free again. |
| Fail open | To end the mode and let all keys through. |
| Gesture | A tap or double tap on a modifier key that opens a mode. For the drag key, it is the choice between two taps and a hold. |
| Chord | A key with modifiers, for example ⌃⌥Space. |
| Cell | What two keys choose. The app and the guide call it a square, and one of its 16 parts a small cell. |
| Guidance | Guided selection, which the app calls Target guidance: the control near the chosen point. |
| Debt | A button that Arpino pressed and that macOS does not show as up yet. |
