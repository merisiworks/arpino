# Arpino for Linux

## Status

The Arch Linux preview runs on x86_64 with KDE Plasma on Wayland. See the [Linux guide](README.md) for installation, permissions, controls and known limits.

Linux and macOS build the same [ArpinoCore](../../Sources/ArpinoCore). LinuxAppAssembly connects the active engine to native Linux services. Two Foundation-only modules in `Compatibility` provide the configuration importer for older layouts and the host interfaces shared by the input, display and rendering code. Regression fixtures also exercise the earlier assembly. Neither module calls macOS or Windows APIs.

Right Ctrl opens Display Grid, then switches between it and Window Grid. Right Alt opens Quick Mode. Direct Free Mode starts unassigned. An explicit assignment takes precedence over the compatibility switch for Ctrl+Shift+M in the tray. New profiles start with Pointer Actions off. A saved choice stays separate from the layout across upgrades and imports.

KWin supplies pointer and front-window information. A port to another compositor would need equivalents for those services in addition to layer-shell and viewporter. The current test target is KWin 6.8.

## Design

| Part | What it does |
| --- | --- |
| `../../Sources/ArpinoCore` | Grid and Quick Mode, key handling, Free Mode, drag, pointer plans, settings, overlay frames and safety checks |
| `Sources/ArpinoLinuxLogic` | Portable Linux policy and state machines, tested in Swift |
| `Sources/CArpinoLinux` | Kernel, Wayland, drawing, AT-SPI, D-Bus, PipeWire and native checks behind a C interface |
| `Sources/ArpinoLinuxNative` | Connects the two |
| `Sources/ArpinoLinux` | Listener, tray and command-line interface |
| `Sources/ArpinoLinuxSettings` and `Sources/CArpinoSettings` | A separate Qt 6 process for Settings, Getting Started or Check Permissions, with no keyboard grab or pointer device |
| `Sources/ArpinoLinuxSelfTest` | Runs the native layer against fake keyboards |
| `Protocols` | The Wayland protocols, with licences. `scripts/linux/generate-protocols.sh` makes the checked-in glue |

The native targets exist only on Linux with `ARPINO_LINUX_NATIVE=1`, so a plain Linux container still builds the portable package.

### Keyboard

- **Idle: only listening.** Ordinary typing goes straight to the desktop and never passes through Arpino.
- **A session owns every keyboard, or there is none.** All are taken (`EVIOCGRAB`) at the moment of the tap, before Core opens a session and before KWin is asked where the pointer is. If that cannot be done at that very moment, none is taken and the tap is dropped; nothing waits and nothing is tried later. Tapping once more is all it takes. Keys Core lets pass are sent again from Arpino's own keyboard; which ones are down there is recorded with that keyboard, not with the one they were typed on.
- **A keyboard or mouse that is there but cannot be read counts as one that is not Arpino's.** It keeps the grid closed and ends an open session. So does one that nobody can describe, or a list of devices that cannot be read. One that goes while Arpino asks what it is does not: Arpino looks once more whether it is there, and only a tap of that moment is dropped. The tray says so, and it is tried again every second. The same holds for a key that may be stuck in the desktop.
- **A keyboard plugged in during a session ends that session at once**, a drag included.
- **A device is known by itself, not by the name of its file** (`LinuxDeviceTable`). The kernel gives the number of a mouse that went to the next device that comes. So each open device is asked whether it is still there, and whatever has its name now is opened anew.
- **A program that holds a keyboard all the time, such as a key remapper, keeps the grid from opening.** The tray says so in one sentence.
- **Keyboards are taken, and given back, only while every key is up**, by a fresh answer of the kernel and with nothing left to read. All rules are in `LinuxKeyCustody`. There is one way back for every case, and it always checks what the desktop saw.
- **A tap opens the grid only if it stood alone** (`LinuxInputRounds`). Any key, button or wheel event on any other device between its press and its release drops it, also keys that a mouse sends. So does anything that leaves this in doubt: two events with the same time stamp or in the wrong order, events the kernel dropped, a device opened or closed meanwhile, a press or release read more than 40 ms late.
- **Something held down on a mouse before the tap drops it as well**, be it a button or a key, and so does a mouse that does not say what is held. A pen that only hovers does not count. When news of a mouse was lost, or one came or went, its buttons are asked for again, so a release nobody saw does not block the next tap.
- **A keyboard that sends one key on two of its devices never opens the grid**, since then no tap stands alone. `arpino --watch-tap` shows in ten seconds whether that is so.
- A key sent to the foreground app cancels a pending click. An AltGr character keeps its identity through repeats and release, even if Right Alt comes up first. A press that came before Right Alt still gets its original release.
- **Events count in the order they happened.** Keyboards and mice are read together and sorted by their time stamps.
- **A loss ends the run.** A keyboard pulled out, a read error, or events the kernel dropped: output stops, everything is let go, whatever was read is thrown away, and both of Arpino's devices are removed and made anew. Arpino listens again after about half a second. After more than three such restarts in a minute it waits for Resume in the tray.
- Which keys are down is asked on a second descriptor. Asked on the one that is read, the kernel would throw away the key events waiting there.
- Devices with movement or mouse buttons are never taken, and a tap on one opens nothing. They are watched during a tap and while a session is active. A physical press, Alt+Tab or Alt+Shift+Tab hands an unfinished selection back to the desktop. A drag retains its own release rules. A keyboard that merely claims to have mouse buttons (Sunshine's does) counts as a keyboard until such a button is pressed. That ends the session, and it is never taken again.

#### At the edges of a session

Taking and giving back cannot be done in the same instant as a key press. What that leaves:

- **After the tap.** A letter pressed in the first 0.3 ms or so goes to the program in front, whole, and the grid does not open. Only a press that falls into the microseconds between the take and the step back from it is lost.
- **A key left down by the take.** The desktop may see a press and miss its release if both fall into the microseconds of the take. A third descriptor gets exactly what the desktop gets, so Arpino knows this. Only then does it release that key on the keyboard itself. This is the only time it writes to a real keyboard. It counts as done only when that descriptor shows the release: another program may have taken the keyboard just then. Until it does, Arpino keeps trying and the tray says so.
- **After the session.** The desktop gets the keys from the start of the give-back on. A press just before it is lost at worst: one letter, never two. KWin ignores the release that follows.

### Letting go

Two things happen, in this order. First the output gate closes (`LinuxOutputGate`). Then keyboards, keys and buttons are let go. Only a new start of listening, Resume included, opens the gate again.

Every press, move and scroll, on both devices, carries the run it was planned in, and only one is written at a time. Closing the gate ends the run and then waits for that write, at most 50 ms; if it has not come back by then, its device is removed. Stops that come together wait for the same end. **So once a stop is complete, whoever called it, no press can follow it.** Only a kernel that hangs both in the write and in the removal can delay that. Then the stop says so: Arpino does not report that it has stopped, does not tell the machine that it may sleep, does not start again, and the tray asks for attention, until the write and the removal are over. The keyboards go back at once all the same. A press that was let through just before the stop does go out, and so does its release. That is intended: the stop is not reported before both are done.

| What goes wrong | What happens |
| --- | --- |
| Arpino crashes or is killed | The kernel gives back the keyboards and releases every key and button |
| The input thread hangs, in Core or in a write to one of Arpino's devices | A guard thread takes everything away after half a second, waiting for no lock, each device on a thread of its own. Arpino recovers by itself |
| The UI thread hangs | The shared watchdog does the same after about 0.35 s. Arpino then waits for Resume in the tray |
| Letting go itself fails | The hold stays recorded, and the device is closed or removed; the kernel then lets go |
| The screen locks, the session goes to the back, the machine sleeps, or none of this can be told | Everything is closed at the first sign, before anything else is asked. It opens again only after a complete new answer that is all good. After a sleep the machine must first have said that it is awake. If the login service starts anew during a sleep, that word may never come; then the tray says so, and choosing Resume counts as it |
| Anything else | **Left Ctrl + Right Ctrl + Escape**, read before Core sees the key, releases everything and pauses |

Each run of listening has a rescue of its own that knows exactly the devices of that run, so a late one cannot reach what a newer run holds. The guard is watching before the first keyboard is taken.

**The one-second bound assumes that the kernel call itself returns.** Closing or removing a device is such a call. If the kernel hangs in it, no program can do better, but the other devices are still let go.

If the emergency keys are pressed while a write to Arpino's mouse hangs, everything is let go within about 0.2 seconds, but as after any other fault: Arpino listens again by itself unless the keys are still held then. Holding them while listening starts, also after unlocking, means pause.

One case is left: a process that is frozen (`SIGSTOP`) keeps what it holds until it continues or is killed.

### Ready

Arpino says that it is ready only once KWin has opened the keyboard and mouse that Arpino has just made: KWin lists its input devices on D-Bus, and each of Arpino's has a number of its own there. All answers have to be good twice in a row, from the same KWin, so that there was a moment at which both devices were open. A Shift sent earlier than that would be lost. The same is asked at every start, for example after Pause or a lock. If KWin does not answer all of it within 0.2 seconds in all, Arpino tries again a few times, and the tray says so.

### Pointer

Arpino's own mouse sends absolute positions over the compositor's whole logical desktop. Its bounding rectangle starts at zero. Each physical pixel is intersected with its output before choosing a representable point on the 16-bit axes. If there is no such point, no move is sent. Repeated moves step aside on the same output. A later move or a changed layout invalidates the old confirmation.

Wayland does not tell programs where the pointer is. A small script inside KWin answers questions about `workspace.cursorPos` over D-Bus. Each question has a number, and KWin reads the position after the question arrived, so **a reading from before the move can never confirm it**, and a pointer that is already in place is asked about afresh. Without an answer that matches, nothing is clicked. The script owes a sign of life after it is started and after every reply. If none comes within 100 ms it is replaced, as it is when KWin starts anew; each further attempt gets twice the time, up to 1.6 seconds. After three failures in a row the tray says so.

The script is loaded when a tap may be starting and unloaded 1.5 seconds after a session. It reports when another app comes to the front. Its file and its name in KWin are different for each running Arpino, so `--check` does not disturb one that runs. A file left behind by a killed Arpino is no longer locked, and is removed at the next start.

Before a move or press, Arpino converts the destination pixel to KWin’s logical coordinates. KWin remembers the window there. A Window Grid or guidance check takes priority over this lookup. If that window comes forward, KWin returns the question number. It sends zero for another window. Only the next change of app can match a submitted action, and only for one second. This lets a click raise its target and lets focus follow an Arpino move. If another app covers the same spot, Core cancels a waiting click. Window Grid also checks the original window before each press.

### Session and tray

An ordinary first launch on an unlocked, active desktop offers Getting Started after configuration is known. Like the Mac, Arpino saves suppression before showing the window. It uses an exclusive first write and reads the marker back off the UI thread. Unknown or damaged markers are left alone. The UI thread rechecks the session, editor and runtime before showing anything. Opening another window, starting a grid or losing the session cancels a pending offer. Login launches stay quiet. A manual first visit also records the offer.

The bus reports an existing lock or sleep before it finishes opening. It returns the connection into a local variable so a synchronous callback can safely refresh the tray. If Arpino starts during sleep it releases the delay inhibitor once output has ended. Virtual devices are created only when the session permits a listening attempt. Failure to create a pair leaves the tray available and output closed.

A second ordinary launch can request Getting Started from the running copy. The local socket is scoped to a user and Wayland display. The receiver checks peer credentials and the executable identity, then checks session state, editor ownership and runtime phase before acknowledging. An existing guide keeps its step. The request cannot resume listening or enable output. A duplicate login launch exits quietly.

Arpino follows the lock screen of one login: a Wayland desktop of this person, as logind lists it. If two such desktops are open and the environment names the other one, it does not start.

Only the system tray may choose from the menu: the owner of `org.kde.StatusNotifierWatcher`, or of an `org.kde.StatusNotifierHost-…` name. **This is not a wall against other programs of the same person.** The session bus lets any of them take such a host name and then choose Resume. Such a program can already press keys and buttons itself through `/dev/uinput` on this machine, so it gains nothing by it.

What was typed is wiped from Arpino's buffers after use, and the kernel is told never to write a memory image of the process.

The optional pause shortcut registers the installed desktop identity with the desktop portal. Only a tray request can start binding. Subsequent launches list the existing assignment without requesting a new one. Only an activation from the current portal and session can toggle pause. While the keyboards are held, Arpino passes a recognized assigned chord through to KDE. Lock and Settings take priority over activation. Turning the shortcut off disconnects the session and leaves KDE's shortcut settings under desktop control.

### Overlay and loupe

`LinuxCoreOverlay` serializes display updates on the UI thread. It checks the presentation generation and live Quick Mode observation on both sides of the commit. The compositor gets one layer-shell surface on the selected output with an empty input region. The display snapshot supplies the scale. A window grid uses a subrectangle in that same coordinate system.

`LinuxCoreDrawList` converts the public frame to Cairo and Pango drawing commands. Each normal grid label has a plate, outline and glyph. The opening uses the Mac 600 ms curve and 17 depth samples to move the paths and label centers, with a four-color edge glow. The selected region comes in over 80 ms with a 200 ms glow. The committed final geometry is available immediately. A key, a new selection or a hide supersedes the animation. Reduced motion, lack of buffer space or a failed animation allocation leaves the final frame usable.

The loupe requires a separate tray choice. A short-lived portal peer requests a single display and passes a PipeWire connection to the renderer. No persistent capture token is requested. `LinuxLoupePlan` maps the chosen square to a crop and places a copy clear of its source. The ordinary grid is hidden over that crop to avoid feeding the picture back into itself. One layer draws the copy, grid, connector and status. The target remains in the original coordinates. KWin can stop sending frames when nothing changes. After 500 ms without a new sample, Arpino commits the layer once to request a fresh frame. Only the stream can extend the 900 ms deadline. The view ends after 30 seconds even if frames keep arriving. Unsupported streams, stale geometry, stale pixels and a timeout fall back to the normal grid. Pausing, locking, changing displays, entering Settings and quitting close the session.

Legacy 4K pictures remain useful for the common rendering primitives and the GTK drag replay. `--render-public` and `--public-surfaces` exercise the public frame path, including an interrupted opening, selection feedback, high contrast, translucent and opaque grids and a synthetic loupe crop without a screen share.

### Window Grid and accessible controls

KWin binds an observation to the front window object. Losing focus, moving, resizing, minimizing or closing the window revokes it. The compositor rechecks the point through the input-transparent overlay. Linux maps the window and client rectangles through a single verified output and checks the final cursor reading before button-down.

Quick Mode and Guided use a short-lived, PID-matched AT-SPI connection to the front application. Only one active, correctly sized root is accepted. Bounds and a hit test must agree. Quick can narrow a busy window by area. Guided outlines the entire visible control and constrains its action point to the chosen cell. After two keys, a suggestion needs at least eight logical points of overlap in each direction, or the full extent of a smaller control. A third key can still choose a finer point. Incomplete walks cannot establish a unique suggestion. A fresh control check runs at confirmation and at submission, including after movement.

Getting Started and Settings read `org.a11y.Status.IsEnabled` from the desktop session. The guide offers to enable discovery before grid practice, including when input permissions are missing. It never offers to disable accessibility. **Not now** advances without changing the desktop. The General pane supports changes in either direction. Both require explicit confirmation and read the result back. The desktop owns this preference. Opening the guide or Settings, checking permissions, loading a layout and enabling Pointer Actions leave it unchanged.

Gecko reports logical extents relative to the Wayland buffer and tests hits in device pixels. KWin provides both the buffer and client origins. The window must be active, showing and match the client size and inset. For visible Gecko descendants without `SHOWING`, require `OPAQUE` to exclude fully transparent links that accept hits. Accept a control only when the point is inside the client and the same owner confirms the hit. Wait for the document geometry within the scan deadline, skip collapsed links, and repeat the hit test before a button name lookup or a pointer action. Other toolkits still require `SHOWING` and a zero root origin.

Single selectable list items, tree items, rows and cells require an interactive state and a simple child structure. A label or image must resolve back to its row. Nested controls are evaluated separately. GTK header buttons exposed by the application use the same checks as content buttons. KWin-drawn decorations are outside the application’s tree.

Quick Mode uses a separate name pass for enabled buttons, checkboxes and radio buttons. A password or terminal in the traversed tree suppresses that pass. A partial set of names cannot establish a unique match. A changed control, label, window or display invalidates the previous target. The Linux implementation never requests a text field’s value.

The public runtime accepts physical modifiers with explicit click keys, including Shift+Space for an extended selection. The pointer adapter checks the held modifiers against the requested gesture at submission. The older synthetic Shift test remains as coverage for the low-level devices and the private GTK fixtures.

### Settings and Getting Started

The listener starts with the public defaults and Linux shortcuts. `LinuxProfileStore` reads `$XDG_CONFIG_HOME/arpino/config.json` as a bounded, partial JSONC document. A complete older Linux or Windows layout goes through the earlier compiler and a checked in-memory conversion. The old guidance preference applies to those profiles and to an installation that never had a layout. A public document owns the setting once it exists.

All successful edits go through the same rules as `arpino check`. Valid edits save immediately. The Qt helper keeps invalid drafts out of the live file and provides undo and redo. When writing, the editor compares the reviewed bytes under a directory lock, preserves the original on the first edit and verifies the result. Reviewed imports and restores recheck both files. A malformed file at startup keeps Pointer Actions off. A malformed live edit keeps the last accepted layout with a tray warning. A valid replacement waits for an idle runtime, including the end of any drag. If the folder moves or disappears, Arpino checks for its return once a second. It reads the replacement when the watch reconnects.

Settings temporarily suspends keyboard listening. The listener checks the saved file on close even if the directory watcher has yet to report a change. Getting Started runs in a separate process while the listener remains available for practice. The tray and guide use the current key legends and bindings. Check Permissions runs the passive checks in a child with a time limit. The JSON report omits the user's paths and device names.

### Install

The General pane offers the login choice only when an installed app, Settings helper and matching desktop launcher are present. The opt-in writes a private, KDE-only file in `$XDG_CONFIG_HOME/autostart` using [XDG Autostart](https://specifications.freedesktop.org/autostart/latest/) and [desktop entry quoting](https://specifications.freedesktop.org/desktop-entry/latest/exec-variables.html). An existing external entry or edited file stays untouched. Settings reads the choice back after every change. The login command checks the active desktop, session type and installed entry before launching. Neither installer opts anyone in. The preference stays with the user through updates and removal.

For native Arch packaging, the local PKGBUILD takes its version and checksum from the checked Linux archive. The isolated makepkg process sees only the recipe, bundle, system tools and the pacman records for the build tools and dependencies. Only the two production programs and the matching Linux profile go into /usr/lib/arpino. The test executable stays in the build tree and is excluded from both downloads. There are no install hooks, services or device rules.

`install.sh` stops before changing anything if a file or link in its way is not exactly what an earlier install made. It writes a list with checksums, whose first line names the installer and its version. Both scripts check the whole list first and change nothing if any line names another place, icon size or kind than this version makes. `uninstall.sh` removes only what is on that list and unchanged.

## Checks

| Command | What it does |
| --- | --- |
| `scripts/linux/test.sh portable` | Shared ArpinoCore and Linux logic. Includes 100,000 random schedules of keys, mice, losses, hotplug and failures, checked after every step against a simulated kernel that uses device names again, holds things down on mice and lets another program take a keyboard. `ARPINO_SCHEDULES` and `ARPINO_SEED` change how many and which; a failure names its seed |
| `scripts/linux/test.sh native` | Checks of the real program parts with isolated keyboards. Toggle and Hold each exercise two destinations and release with U and Escape. The harness filters out physical keyboards and captures its own output |
| `scripts/linux/test.sh desktop [built [results-parent]]` | Run the isolated KDE, Qt, native and installer checks in sequence. Uses a debug build if no binary folder is given. Keeps logs and images in a new directory. No live desktop tests |
| `scripts/linux/profile-check.py <arpino>` | Check JSONC, schema, standalone guidance, diagnostics, missing files and links in a private home |
| `arpino-selftest --render-public <folder>` | Draw the new public frames offscreen |
| `scripts/linux/nested-kwin.sh <arpino-selftest> --public-surfaces` | Check timing, interruption, scaling, blur and loupe on the real Wayland layer |
| `scripts/linux/overlay-pictures.sh <arpino-selftest> <folder>` | 4K overlay at 145% in a private KWin. Check timing, clipping and placement during motion. Compare settled openings, interrupted selection, delayed frames and repeated hide against the static pictures. Run the GTK drag test through the visible overlay |
| `scripts/linux/start-check.py --welcome <arpino>` | Isolated install with no uinput. Exercise the real login entry, initial lock, sleep, inactive desktop, optional discovery, cancellation, first welcome, manual reopening and damaged preference |
| `scripts/linux/start-check.py <arpino>` | Starts the real program where it can see no keyboard, with a login service and lock screen of its own: which login, locking, a slow lock screen, sleep, a KWin that does not open Arpino's devices, Resume after a sleep nobody ended, tray and who may use it, `--check` beside it, reopening the guide, refused requests from other executables, settings reload, quitting |
| `scripts/linux/cursor-check.py <arpino-selftest>` | A stand-in KWin that restarts, forgets a question, refuses or loses the script, or loads one that stays silent. Every question must still be answered |
| `scripts/linux/pause-check.sh <arpino-selftest>` | Bind and reconnect through the real desktop portal, KDE backend and global accelerator in a private desktop with a temporary application entry |
| `scripts/linux/window-check.py <arpino-selftest> [pictures]` | Isolated KWin, GTK controls and header buttons, guide feedback, changing windows, 100% and 145% scaling, and US, German and French keyboard legends |
| `scripts/linux/keyboard-layouts.sh <arpino-selftest>` | Check accents, alternate letter arrangements and Latin fallback in eight isolated KWin sessions |
| `scripts/linux/window-check.py --displays <arpino-selftest> [pictures]` | Two virtual displays at 100% and 145%. Check the overlay on each screen, a spanning window, a scale change on the other screen and GTK clicks through the overlay. Check both modifier states and the three selected rows. Disable a button after readback and a list row while Shift is held and require that neither gets a click. The test-only libei helper verifies the virtual KWin process and private socket. |
| `scripts/linux/firefox-check.py <build directory> [--guide] [--kiosk]` | Offline Firefox, a fresh profile and a private KWin. Enable accessibility from Settings or Getting Started, check the desktop state and verify real Quick Mode labels and Guided targets at 145% or 100% fullscreen. |
| `scripts/linux/settings-check.py <arpino-settings> [pictures]` | Real Qt windows, missing permissions, refresh, AT-SPI discovery, installed login preference, automatic save, invalid drafts, Mac import, stale review, export, restore and damaged-file recovery |
| `scripts/linux/settings-keyboard.sh [pictures]` | Qt keyboard and practice tests with light and dark palettes and three window sizes |
| `scripts/linux/package-arch-check.sh <package> <archive>` | Check host dependencies, install and remove in a private pacman root, and compare the executable, helper and profile with the release archive |
| `scripts/linux/package-check.sh <archive> [older-bundle]` | Verify the release archive and installer without Swift in a temporary home. Optionally upgrade and roll back against a trusted older bundle |
| `scripts/linux/install-check.sh <folder>` | Installs and uninstalls in throw-away home folders |
| `arpino-selftest --ask-pointer` | Times questions to KWin. Moves and presses nothing |
| `arpino-selftest --live-desktop` | Pointer mapping, read-back and clicks through the overlay on the real desktop, on a window of its own. Does not start while anything is held, waits for 60 quiet seconds, stops for good at any sign of use, and looks once more right before every press, after everything else was asked. It passes only if the pointer is back where it was. The self-test tries out its moves and presses with a mouse held back from the desktop |
| `arpino --check [--json \| --window]` | Reports hardware, desktop access, the saved Pointer Actions choice and which layout would load. It does not take the keyboards, send input or write settings |
| `arpino --watch-tap` | For 10 seconds, shows which device each key press comes from and whether it was Right Ctrl, never which other key it was. Then says whether each tap came alone. Takes nothing |

## Hardware checks and limitations

1. `arpino-selftest --live-desktop` requires a dedicated, unlocked, idle test desktop. It moves the pointer.
2. The first supervised run of this candidate on real keyboards, including custom shortcuts, AltGr and emergency release.
3. Active-window targeting requires the visible part of a window to lie on a single display. Spanning windows and overlapping display layouts are refused.
4. **A key combination that opens Arpino also reaches the program in front.** Arpino only listens while idle, so it cannot swallow one. Letters typed while the combination's keys are still down can reach that program too. A tapped modifier has neither problem.
5. KWin decorations and apps without an accessible tree need the ordinary grid. Check Shift-click ranges in individual applications and test the loupe with a real portal share at different display scales.
6. Keyboards with a touchpad or pointing stick on the same device node are not taken, so the Grid cannot be used from them.
7. The virtual compositor suite covers 33 layouts and variants including non-Latin fallback. Physical keyboard layouts and application-specific AltGr behavior need hands-on checks.
8. The KWin suite covers two virtual screens with different scales. Check physical monitors, especially pointer movement near the seam and unplugging an active output.
9. The legacy `clickDownMilliseconds` option has no corresponding setting in the public format.
10. Verify custom shortcuts and modifier-assisted clicks with the user’s keyboard remapper and application shortcuts.
11. An input device that is neither keyboard nor mouse, such as a power button or media keys, and cannot be read does not keep the grid closed. A key on it during a tap would go unnoticed.
12. A program that takes a keyboard for a moment while a key is down on it, and alone sees the release: Arpino and the desktop both believe that the key is still down until it is pressed once more. Until then no tap counts. A program that takes a mouse cannot be noticed at all.
13. A key pressed on a mouse during an open grid goes to the program in front, because mice are never taken.
14. KWin's Shake Cursor effect, on by default, makes the pointer large for two seconds when it goes back and forth quickly. The live check sets it off, and so can steering to and fro in Free Mode at five turns a second. Single jumps, fine steps and drags do not. It changes only the picture: clicks and the pointer position stay right.
