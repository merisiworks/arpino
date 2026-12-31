# Contributing to Arpino

Thank you for your help. Bug reports, fixes, tests and documents are all useful. So is a report from an unusual keyboard.

## Before you write code

- **A bug or a small fix:** open a pull request.
- **A new feature, or a change to what a key does:** open an issue first. People build muscle memory on these keys, so we discuss the behavior before the code.
- **A security problem:** follow the [security policy](.github/SECURITY.md).

Merisi Works decides what Arpino does and how it feels. We explain a decision in the issue or the pull request.

## Set up

For Linux, see the [Arch build instructions](platforms/linux/README.md#from-a-source-checkout). The portable tests need Swift only. Native desktop checks create virtual input devices, so use a disposable test system.

### macOS

You need an Apple silicon Mac with macOS 27.2 or later, and Apple's command line tools, version 27.2 or later. Xcode itself is not necessary, but you can open the folder in it. There are no package dependencies.

```sh
git clone https://github.com/merisiworks/arpino.git
cd arpino
scripts/test.sh
```

The tests run one at a time, because many of them use real timers and the main run loop. After the build, a full run takes two to four minutes.

If the build of the tests stops with `plugin for module 'TestingMacros' not found`, update the command line tools. Versions before 27.3 can show this error at random.

To see Settings and Getting Started in the light and the dark look without the app, let a test draw them as PNG files:

```sh
ARPINO_PICTURES=/tmp/arpino swift test --no-parallel --filter WindowPictureTests
```

To try your change in the app, quit Arpino, build it with `scripts/build-app.sh`, and open `build/Arpino.app`. [INSTALL.md](INSTALL.md#build-from-source) explains the signing options. A build from source is a different app to macOS than a signed release, so it needs its own permission.

If a click goes wrong, build with `scripts/build-app.sh --debug`. That build logs each step of the pointer, and at which check Arpino refused one. The overlay or the note near the pointer says why. The log contains no keys, positions or names. To follow it:

```sh
/usr/bin/log stream --level debug --predicate 'subsystem == "works.merisi.arpino"'
```

## Find the code

| Folder | Contents |
| --- | --- |
| `Sources/ArpinoCore` | What each key does, targets, settings, safety rules. Foundation only. |
| [`platforms/linux`](platforms/linux/PLAN.md) | Linux settings, tray, input, display, tests and Arch packaging |
| `Sources/ArpinoMac` | The macOS side: keyboard, pointer, Accessibility, overlay, Settings window |
| `Sources/Arpino` | The program: it makes the parts and connects them |
| `Resources` | The icon and the `Info.plist` |
| `Tests` | One folder for `ArpinoCore` and one for `ArpinoMac` |
| `tutorial` | The web tutorial, and the pictures in the README |
| `docs` | The documents |

[Architecture](docs/architecture.md) describes how the parts work together, and why.

## Rules for input and clicks

Arpino hears every key press and can click anywhere. These rules have no exceptions:

1. **One way out.** All pointer output goes through the pointer effect output in `ArpinoMac`. No other code posts an event.
2. **One key press, one action.** An automatic step never clicks. A repeated key event is not a new key press.
3. **Check at the last moment.** Do not use an old answer about a window, a control or a permission to approve a click.
4. **If in doubt, do nothing.** When a check fails or takes too long, the action does not happen, and Arpino tells the person why.
5. **Always release.** Each path that can press a mouse button must also have a path that releases it.
6. **Keep nothing.** Do not save or log keys, names of controls, window titles or pictures.
7. **Tests post no events.** Use the recorded output in the tests. A test must never move the real pointer.

A change to these parts needs a careful review. Keep it small, and separate from other work.

## Write the change

- Put a decision in `ArpinoCore`, where a test can reach it without a Mac window. Keep `ArpinoMac` thin.
- Add a test that fails without your change. Many tests act at one exact moment, with `Hook`. If that moment never comes, the run fails and names the line of the test.
- Write a comment only to explain why. The code shows what.
- If a person can see the change, update the documents in the same pull request: the README, the page in `docs/` and the tutorial.
- Add a line to [CHANGELOG.md](CHANGELOG.md) under **Unreleased**.

Messages in the app follow two rules. Say what occurred, then say what to do. Use the words that the person sees in the menu and in Settings.

## Send it

1. Sign off each commit with `git commit -s`. This line states that you have the right to give us the code, as the [Developer Certificate of Origin](https://developercertificate.org) describes. There is no other agreement to sign.
2. In the pull request, say what you tested and what you did not test. “I have no ISO keyboard” helps us.
3. Keep private data out: typed text, screenshots, logs, window titles, file paths and account names.

Your contribution is available under the [Apache License 2.0](LICENSE), as is the rest of the code.

## Test on real keyboards

Automated tests cannot tell us how a mode feels, or how a firmware sends its keys. Reports from real keyboards are very useful, for example:

- a recipe from [Keyboards and firmware](docs/keyboards.md) that works, or that needs a change
- a physical ISO or JIS keyboard
- a layout other than US
- a split keyboard, or a keyboard with home-row modifiers

Name the keyboard, the firmware and its version, the layout in macOS, and what you tried.
