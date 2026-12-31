# Wayland protocol files

Copied unchanged, so a build needs only libwayland-client.

| File | Source | Licence |
| --- | --- | --- |
| xdg-shell.xml, viewporter.xml, fractional-scale-v1.xml, xdg-output-unstable-v1.xml, ext-background-effect-v1.xml | wayland-protocols 1.50 | MIT, COPYING.wayland-protocols and in each file |
| wlr-layer-shell-unstable-v1.xml | wlr-protocols, version 5 of the interface | permissive, in the file |

`scripts/linux/generate-protocols.sh` turns them into the C files in
`Sources/CArpinoLinux/protocol`, which are checked in.

For range selection, `wayland.c` also declares the short wire interface for
[KDE keystate v5](https://invent.kde.org/libraries/plasma-wayland-protocols/-/blob/master/src/protocols/keystate.xml)
directly. Older compositors cannot distinguish held, latched and locked
modifiers. Ordinary clicks and keyboard navigation work without this interface.
