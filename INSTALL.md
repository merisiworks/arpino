# Install Arpino

## Arch Linux preview

Use a fully updated x86_64 system with KDE Plasma on Wayland. You need KWin 6.8 or later, Qt 6.12 or later and glibc 2.44 or later.

1. Read the [prerequisites](platforms/linux/README.md#prerequisites).
2. [Install the signed package with pacman](platforms/linux/README.md#install-with-pacman). For a different method, see [Install for one user](platforms/linux/README.md#install-for-one-user).
3. Run `arpino --check` as your regular user. If a check fails, see [Device access](platforms/linux/README.md#device-access).
4. Open **Arpino** from the application menu. Follow [Start here](platforms/linux/README.md#start-here) to try the grid.

See [Update or remove](platforms/linux/README.md#update-or-remove) for later changes.

## macOS

You need a Mac with Apple silicon and macOS 27.2 or later. Arpino does not open on an earlier version.

[Download the latest release](https://github.com/merisiworks/arpino/releases/latest), open the ZIP and drag **Arpino.app** to **Applications**. The app is signed with Developer ID and notarized by Apple.

If you use Homebrew, you can trust just the Arpino cask and install it.

```sh
brew tap merisiworks/tap
brew trust --cask merisiworks/tap/arpino
brew install --cask merisiworks/tap/arpino
```

Choose one install method. If you already have a source build, quit it and move it out of `~/Applications` first. The signed release needs its own macOS permission.

- [Build from source](#build-from-source)
- [First launch](#first-launch)
- [Permissions](#permissions)
- [Update](#update)
- [Uninstall](#uninstall)

## Build from source

Building the app takes about a minute.

You need Apple's command line tools, version 27.2 or later. To install them, run `xcode-select --install`. If you have an older version, update it in **System Settings → General → Software Update**. Xcode itself is not necessary. If you have it too, the build uses the tools that `xcode-select -p` shows. If that is an older Xcode, update it, or put `DEVELOPER_DIR=/Library/Developer/CommandLineTools` before the last command below.

```sh
git clone https://github.com/merisiworks/arpino.git
cd arpino
scripts/build-app.sh --install
```

The script builds the app, signs it, and copies it to `~/Applications/Arpino.app`. It downloads nothing.

**Sign each build with the same certificate.** macOS connects the permission to the signature. If the signature changes, you must give the permission again.

- The script uses your **Apple Development** certificate if you have one. A free Apple Account is enough to make one, but this step needs Xcode: add the account under **Settings → Accounts**, and then choose **Manage Certificates**.
- At the first build with a certificate, macOS can say that “codesign wants to sign using key … in your keychain”. Enter the password of your Mac, and click **Always Allow**. Then it does not ask again.
- To use a different certificate, add `--sign "Certificate name"`.
- Without a certificate, the script makes an ad hoc signature. This works, but you must give the permission again after each build. macOS does not ask for it. Its list still shows the entry of the old build, so [remove Arpino there and add it again](docs/troubleshooting.md#arpino-asks-for-a-permission-that-is-already-on). **Getting Started** opens by itself then and helps you.

## First launch

1. Open Arpino. Its icon is in the menu bar. There is no Dock icon.
2. Follow **Getting Started**, which opens by itself. Give the [permission](#permissions) first, and then open the grid one time.
3. Turn on **Pointer Actions** in the same window. Until then, Arpino shows its targets but does not click.
4. Make your first click on the yellow button. The three rows of the window then have a check mark.

To have Arpino after each start of your Mac, turn on **Open Arpino at login** in **Settings → General**.

Then read the [user guide](docs/guide.md), or try the modes in the [tutorial](https://merisi.works/pages/arpino-tutorial) in your browser.

## Permissions

Arpino needs one permission: to hear its keys, to find controls and to move the pointer. **Open System Settings** in Getting Started shows the right page. A small window beside that page shows you the steps.

**In macOS 27.3 or later,** the page has the name **System & App Protection Override**:

1. Click **+** below the list, and then **Arpino**.
2. Click **Override System Protections**. Do not click the blue button **Choose Apps**.
3. Click **OK** at each of the five warnings. Scroll down for the last ones. Then click **Allow System & App Protection Override**.
4. Enter your password.

The red warnings name everything that an app could do with this permission. macOS has no smaller one that is sufficient: with **Choose Apps**, Arpino gets no keys and cannot click. Read what Arpino does with the permission in the [threat model](docs/threat-model.md).

**If you have clicked Choose Apps already,** Arpino is in the list, but not with the right permission. Click **Done**, select Arpino in the list, click **−** and enter your password. Then add it again with the steps above.

While Arpino listens, macOS shows that in the menu bar next to Arpino's icon. To make this symbol small, open the details of Arpino in the list, and turn off **Live Activity**.

**In macOS 27.2,** the page has the name **Device Control and Data Access**. The first time, macOS shows a message of its own. Click **Open System Settings** in it. Then turn on the switch for Arpino. The permission stays valid when you update to macOS 27.3.

**Screen Recording** is a second permission, only for the [loupe](docs/guide.md#loupe). The loupe is off by default. After you turn it on, click **Allow Screen Recording…** below it. macOS asks one more time when the loupe opens for the first time. If Arpino is on in System Settings and still asks for the permission, quit Arpino and open it again.

## Update

Arpino does not look for updates, because it has no network code. To hear about new versions, choose **Watch → Custom → Releases** on GitHub.

1. Choose **Quit Arpino**. Wait until the icon is gone from the menu bar.
2. Use the method you installed with.
   - **Homebrew** — run `brew upgrade --cask merisiworks/tap/arpino`.
   - **ZIP** — [download the new release](https://github.com/merisiworks/arpino/releases/latest) and replace Arpino in Applications.
   - **Source** — run these commands in the repository.

   ```sh
   git pull
   scripts/build-app.sh --install
   ```

3. Open Arpino. Your settings stay as they were. If the build has no certificate, [give the permission again](docs/troubleshooting.md#arpino-asks-for-a-permission-that-is-already-on).

The last line of the Arpino menu shows the version.

## Uninstall

1. In **Settings → General**, turn off **Open Arpino at login**.
2. Choose **Quit Arpino** and delete the app. For Homebrew, run `brew uninstall --cask arpino` instead of deleting it manually.
3. In **System Settings → Privacy & Security**, open the page of the permission, select Arpino and click **−**. If you used the loupe, do the same under **Screen & System Audio Recording**.
4. Delete these files if you do not want to keep your settings:

   ```text
   ~/.config/arpino
   ~/Library/Preferences/works.merisi.arpino.plist
   ~/Library/Preferences/works.merisi.arpino.dev.plist
   ```
