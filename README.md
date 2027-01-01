<p align="center">
  <img src="docs/media/icon.png" alt="" width="104" height="104">
</p>

<h1 align="center">Arpino</h1>

<p align="center">
  <strong>Use your keyboard to point, click, drag and scroll on your Mac or Arch Linux desktop.</strong>
</p>

<p align="center">
  <a href="https://merisi.works/pages/arpino-tutorial"><strong>Try it in your browser</strong></a>
  &nbsp;·&nbsp; <a href="https://github.com/merisiworks/arpino/releases/latest">Download for Mac</a>
  &nbsp;·&nbsp; <a href="platforms/linux/README.md">Arch Linux preview</a>
  &nbsp;·&nbsp; <a href="docs/guide.md">User guide</a>
</p>

On a Mac, tap **Right Command** to open the grid. On Arch Linux, tap **Right Ctrl**. Type the two letters over your target. Press **Space** to click.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/media/grid-light.svg">
  <img src="docs/media/grid-dark.svg" alt="Right Command opens a grid of letters over a mail window. W picks the row and L picks the column. Arpino outlines the Reply button and moves the pointer to it. Space clicks it.">
</picture>

The same keys always reach the same spot. Once you know the letters, you can type them from memory.

## Quick Mode

Tap **Right Option** on a Mac or **Right Alt** on Linux to label the controls in a window. Type a label and press **Space**. To find a control by name, press **/**.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/media/quick-light.svg">
  <img src="docs/media/quick-dark.svg" alt="Right Option puts a letter on each control in a file window. Q picks the Downloads folder. Space clicks it and the folder opens.">
</picture>

## Fine aim

When Arpino outlines a control, the small grid stays faintly visible. Type a third letter to pick one of its 16 cells.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/media/aim-light.svg">
  <img src="docs/media/aim-dark.svg" alt="Four small color buttons share one square in the corner of a poster editor. A picks the top row, Y picks the last column and J picks the orange button. Space clicks it and the sky turns orange.">
</picture>

## Free Mode

Press **M** in the grid. Steer with **W A S D**. Use the arrow keys for small adjustments.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/media/free-light.svg">
  <img src="docs/media/free-dark.svg" alt="M closes the grid and starts Free Mode in a music window. D moves the pointer right and S moves it down to the Play button. Space clicks it, and Escape leaves Free Mode.">
</picture>

## Drag

Press **U** to pick up an item. Choose its destination and press **U** again to drop it.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/media/drag-light.svg">
  <img src="docs/media/drag-dark.svg" alt="G and H pick a card on a task board, and U picks it up. H and W pick a gap in the last column, and U drops the card there.">
</picture>

<sub>These animations use the same simplified examples as the [interactive tutorial](https://merisi.works/pages/arpino-tutorial).</sub>

## Get started

### Arch Linux preview

The [Arch Linux preview](https://github.com/merisiworks/arpino/releases/tag/linux-v0.3.0) runs on x86_64 PCs with KDE Plasma on Wayland.

1. Read the [prerequisites](platforms/linux/README.md#prerequisites).
2. [Install Arpino with pacman](platforms/linux/README.md#install-with-pacman).
3. Run `arpino --check` as your regular user. For missing permissions, see [Device access](platforms/linux/README.md#device-access).

New profiles start with Pointer Actions off. For emergency release, press **Left Ctrl + Right Ctrl + Escape**.

### macOS

Arpino is free and open source for Apple silicon Macs running macOS 27.2 or later. [Download the signed, notarized ZIP](https://github.com/merisiworks/arpino/releases/latest) or use Homebrew.

```sh
brew tap merisiworks/tap
brew trust --cask merisiworks/tap/arpino
brew install --cask merisiworks/tap/arpino
```

Start in preview mode. Arpino only clicks after you enable **Pointer Actions**. Press **Escape** to exit a mode.

Arpino needs [system-wide permission](INSTALL.md#permissions) to detect shortcuts, find controls and move the pointer. macOS 27.3 calls this **System & App Protection Override**. Only the optional loupe needs Screen Recording. Arpino does not log keystrokes and has no network code. [How Arpino handles your data](docs/threat-model.md)

## Learn more

- [User guide](docs/guide.md) · [Keyboard layouts and firmware](docs/keyboards.md) · [Settings](docs/configuration.md)
- [Troubleshooting](docs/troubleshooting.md) · [Known limits](docs/guide.md#limits) · [Support](.github/SUPPORT.md)
- [Architecture](docs/architecture.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Report a security issue](.github/SECURITY.md)

## License

Arpino by [Merisi Works](https://merisi.works) is available under the [Apache License 2.0](LICENSE). [Third-party licenses](THIRD_PARTY_LICENSES.md) apply separately.

The license excludes the Arpino and Merisi Works names, the Merisi mark and the app icon. Use your own name and icon if you distribute a modified version.
