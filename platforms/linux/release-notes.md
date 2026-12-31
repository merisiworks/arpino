# Arpino 0.3.0 for Arch Linux

This first public preview is for **Arch Linux x86_64 with KDE Plasma on Wayland**. It uses the same pointing engine and settings format as Arpino 1.0.1 for Mac. The Linux shortcut for the grid is **Right Ctrl**. For Quick Mode, tap **Right Alt**.

## Install

Follow the [Arch installation guide](https://github.com/merisiworks/arpino/blob/linux-v0.3.0/platforms/linux/README.md#install-with-pacman) to verify and install **arpino-0.3.0-5-x86_64.pkg.tar.zst**. The other archive is for users who prefer a per-user installation. Use one method only. This release requires KWin 6.8+, Qt 6.12+ and glibc 2.44+.

The public signing key is `arpino-linux-release.asc`. Its primary fingerprint is `F337 3F0E 3464 A86D A77B  1010 993E 042F AB85 2A29`. The package, per-user archive and `SHA256SUMS` each have a detached `.sig` file. Verify the fingerprint against the [key in the repository](https://github.com/merisiworks/arpino/blob/linux-v0.3.0/platforms/linux/arch/fingerprint).

## Your first session

1. Run `arpino --check` as yourself. Review [device access](https://github.com/merisiworks/arpino/blob/linux-v0.3.0/platforms/linux/README.md#device-access) before granting keyboard, pointer or virtual input permissions. These rights apply to other programs running as you too.
2. Open **Arpino** from the application menu. Look for the seven-dot hand in the tray. A new installation starts in preview. Upgrades keep your saved Pointer Actions choice.
3. **Getting Started** offers to find buttons and links in Firefox and other supported apps. Choose **Enable Desktop Accessibility…** and confirm, or choose **Not now** to continue without it. Enabling it lets other accessibility tools inspect controls across your account, even after you quit Arpino.
4. Tap **Right Ctrl**, type the two letters over the practice button and press **Escape**. Turn on **Pointer Actions** from the tray only when you are ready to control the pointer in other apps.

**Left Ctrl + Right Ctrl + Escape** releases held input and pauses Arpino. A restart can restore your saved opt-in.

## What to try

- With desktop accessibility on, focus Firefox and tap **Right Alt**. You can change this option in **Settings → General → Control discovery** or revisit **Getting Started** from the tray.
- The default grid keeps targets sharp with a light tint. **Settings → Appearance → Blur behind grid** turns on optional desktop blur.
- Point and click with the grid, steer with Free Mode and select named controls in Quick Mode.
- Import an exported Mac layout in Settings. Preview the changes before applying them.
- Try the optional loupe by selecting a display in KDE’s sharing dialog. Arpino keeps the cropped preview in memory.

## Known limits

Quick Mode and target guidance depend on the accessibility information offered by each app. Use the grid when no control labels appear. Avoid overlapping displays and windows spanning multiple screens. Keyboards with a built-in pointer on the same input node cannot open the grid. Other desktops, X11 and ARM are outside this preview.

Please include the Arpino and Plasma versions, keyboard layout and steps in [bug reports](https://github.com/merisiworks/arpino/issues). Leave out typed text, terminal output, screenshots and personal paths. Report [security issues privately](https://github.com/merisiworks/arpino/security/policy).
