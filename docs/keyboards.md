# Keyboards and firmware

Arpino works with every keyboard that macOS accepts. It needs no driver and no special firmware. It reads the key events that macOS receives, after your firmware and your remapping tool have changed them. This is also true for keys that you hold.

- [Choose the opening keys](#choose-the-opening-keys)
- [QMK, ZMK and Karabiner](#qmk-zmk-and-karabiner)
- [Macros](#macros)
- [Home-row modifiers](#home-row-modifiers)
- [Colemak, Dvorak and other layouts](#colemak-dvorak-and-other-layouts)
- [Small keyboards](#small-keyboards)
- [Encoders](#encoders)

## Choose the opening keys

The grid, Quick Mode and Free Mode each have an opening key. Choose them in **Settings → Shortcuts** or in the [settings file](configuration.md#shortcuts). There are three kinds.

**F13 to F20.** One key opens the mode, alone or with any modifiers. macOS has no job for most of these keys, so this is the best choice if your firmware can send them. F14 and F15 can be the brightness keys of macOS. macOS has no F21 to F24.

**A tap of a modifier key on the right side:** Command, Option, Control or Shift, one or two times. The tap must be alone and at most 350 ms long. A tap that is as short as one key report is enough. One key can open only one mode, so one tap and two taps of the same key cannot open different modes.

macOS sees these taps too. It can use two presses of Command for Siri, and two presses of Control for Dictation. If you use one of these, choose a different key here or there. The app in front also sees each tap. In a remote desktop or a virtual machine, a tap can open the Start menu. F13 to F20 and the key shortcuts below go only to Arpino, so use one of these there.

**A key shortcut.** Use at least two modifiers. One of them must be Command or Control. The last key can be a letter, a digit, a punctuation key, an arrow key, or one of F1 to F20. It can also be Space, Return, Tab, Delete, Page Up or Page Down. Meh (⌃⌥⇧) and Hyper (⌃⌥⇧⌘) work. Arpino refuses combinations that macOS uses for itself, such as ⇧⌘4, ⌃⌘Q or Hyper with the period. For ⇧⌘Q and ⌃⌘Q, it looks at the position of Q on a US keyboard. If your layout has Q at another position, do not choose them. ⌃⌘Q always locks the Mac, also if a shortcut of Arpino has these keys on your layout. Arpino ignores Fn.

## QMK, ZMK and Karabiner

| Key | QMK and VIA | ZMK | Karabiner-Elements |
| --- | --- | --- | --- |
| F13 | `KC_F13` | `F13` | `f13` |
| Right Command | `KC_RGUI` | `RGUI` | `right_command` |
| Right Option | `KC_RALT` | `RALT` | `right_option` |
| Delete | `KC_BSPC` | `BSPC` | `delete_or_backspace` |

In Arpino, Delete is the key that deletes to the left. `KC_DEL`, `DEL` and `delete_forward` have no job, so they go to your app.

The examples below send F13 for the grid. They need this in the settings file, or the same choice in the Settings window:

```jsonc
{ "shortcuts": { "grid": "F13", "quickMode": "F16", "freeMode": "F17" } }
```

With `KC_RGUI`, `RGUI` or `right_command` in place of F13, they work with the default settings.

The QMK and ZMK examples send the right keys in the test programs of these projects. Nobody has tested the examples with Arpino on a physical keyboard yet. If one does not work for you, [tell us](https://github.com/merisiworks/arpino/issues).

### QMK

One thumb key that changes the layer when you hold it, and opens the grid when you tap it:

```c
LT(1, KC_F13)
```

A combo of the comma and the period that opens the grid:

```c
// rules.mk needs COMBO_ENABLE = yes
const uint16_t PROGMEM arpino_grid[] = {KC_COMM, KC_DOT, COMBO_END};
combo_t key_combos[] = {
    COMBO(arpino_grid, KC_F13),
};
```

### ZMK

```dts
&lt 1 F13
```

```dts
/ {
    combos {
        compatible = "zmk,combos";
        combo_arpino_grid {
            timeout-ms = <50>;
            key-positions = <32 33>;
            bindings = <&kp F13>;
        };
    };
};
```

Change `key-positions` to the positions on your own keyboard.

### Karabiner-Elements

This rule keeps Control on Caps Lock when you hold it, and opens the grid when you tap it:

```json
{
  "description": "Caps Lock: hold for Control, tap for the Arpino grid",
  "manipulators": [
    {
      "type": "basic",
      "from": { "key_code": "caps_lock", "modifiers": { "optional": ["any"] } },
      "to": [{ "key_code": "left_control", "lazy": true }],
      "to_if_alone": [{ "key_code": "f13" }]
    }
  ]
}
```

## Macros

A macro can open the grid and click a spot, because the same keys always reach the same spot. In the grid, it needs no delays: Arpino keeps every key and uses them in order.

Start a macro when Arpino is ready, no mode is open and no mouse button is down. The pointer must be on the display that you want. While Arpino is paused or not open, your keyboard sends the same keys, and they all go to the app in front. If the display grid is open already, its key opens the window grid. The same keys then click a different spot.

This QMK macro clicks the spot under W, L and J:

```c
SEND_STRING(SS_TAP(X_F13) SS_TAP(X_W) SS_TAP(X_L) SS_TAP(X_J) SS_TAP(X_SPACE));
```

The space clicks what is marked at that moment. That is the spot, or a control in the same small cell if Arpino has outlined it already. For the exact spot in every case, set **Target guidance** to **Off** in **Settings → General**. The third key then clicks by itself, so leave out the space:

```c
SEND_STRING(SS_TAP(X_F13) SS_TAP(X_W) SS_TAP(X_L) SS_TAP(X_J));
```

This macro drags an item from that spot to the square under G and H. It begins with U, so it works with both settings of **Target guidance**. The drag key must have its default gesture, a tap to pick up and a tap to drop:

```c
SEND_STRING(SS_TAP(X_F13) SS_TAP(X_U) SS_TAP(X_W) SS_TAP(X_L) SS_TAP(X_J) SS_TAP(X_U) SS_TAP(X_G) SS_TAP(X_H) SS_TAP(X_U));
```

This one clicks the control with the name *Save* in the front window, for example a button or a link. F16 opens Quick Mode, two slashes ask for a control with exactly this name, and Space clicks it:

```c
SEND_STRING(SS_TAP(X_F16) SS_TAP(X_SLASH) SS_TAP(X_SLASH) "save" SS_DELAY(700) SS_TAP(X_SPACE));
```

- These macros use the default keys of Arpino, and F13 and F16 as shortcuts for the grid and for Quick Mode. If you change a key in Arpino, change it in the macro too.
- `SS_TAP` sends a position on the keyboard, and Arpino reads positions. So these parts are right with every layout in macOS. Only the name is text. If your layout in macOS is not a US layout, include its header for the name. QMK has some of these headers especially for macOS, for example `sendstring_german_mac_iso.h`. The header changes every text in your macros, so never write a key of Arpino as text.
- A macro for Quick Mode needs names and not labels, because the labels change with the window. Use two slashes. With only one, a part of a name is enough, so `save` can also find *Don't Save*. On a layout with a letter at the position of the slash, such as Dvorak, two slashes do not work.
- After two slashes, Arpino clicks a control only if no other one can have this name. It compares the controls that Quick Mode finds: those in the part of the front window that is on this display or, after Tab, in the area that you chose. It clicks nothing if no control has the name, or more than one. It also clicks nothing if Arpino [cannot find every control](troubleshooting.md#quick-mode-finds-few-controls-or-none), for example because the app is too slow. Quick Mode then stays open and says why.
- Such a macro needs the delay. Arpino clicks a control only after it has shown you the control, so a Space that comes too early does nothing.
- A macro can also open the window grid. While Arpino still reads the front window, it keeps the keys.
- If the macro types text after a click, put `SS_DELAY(50)` before the text. After a click on a control, use `SS_DELAY(500)`. Arpino asks the app about the control again before it clicks, and some apps answer slowly. Until macOS has the click, the keys stay with Arpino.
- To try a macro without clicks, turn off Pointer Actions. Then Arpino only shows where it would click.

## Home-row modifiers

**The tap of a held key.** A key such as `RGUI_T(KC_K)` sends Right Command when you hold it. If you hold it a little too long and release it without another key, macOS receives a tap of Right Command alone. Arpino then opens the grid. To prevent this, do one of these:

- Open the grid with F13 to F20 or with a key shortcut.
- Use the left-side modifiers on both hands, for example `LGUI_T(KC_K)`. Almost all Mac shortcuts treat left and right the same.
- Open the grid with a double tap.

**Free Mode.** You hold W, A, S and D to steer, and a home-row modifier takes these holds away. Choose other keys in **Settings → Shortcuts → Free Mode keys**, for example the arrow keys of your navigation layer. These arrow keys then steer and make no exact steps. With Control, Option or Command, they still go to the app in front. You can also use a layer without home-row modifiers.

**The grid.** You only tap keys there, so home-row modifiers do not matter if your firmware sees each key as a tap. Keys that overlap when you type fast can become modifiers. In QMK, this occurs with `PERMISSIVE_HOLD` or `HOLD_ON_OTHER_KEY_PRESS`. In ZMK, it is the default of `&mt`. [`FLOW_TAP_TERM`](https://docs.qmk.fm/tap_hold#flow-tap) in QMK and [`require-prior-idle-ms`](https://zmk.dev/docs/keymaps/behaviors/hold-tap) in ZMK make it rarer: a key that comes quickly after another letter is then a tap.

These two options look at the key before. For the first letter, this is the opening key. QMK does not count F13 there, and ZMK does not count a modifier such as Right Command. So the first letter can still become a modifier. This depends on the opening key, on your speed and on the firmware. If it occurs, release the first letter before you press the second one.

W, A, S and D can also move the target in the grid. Turn this on in **Settings → Behavior → Nudge**. Then hold a click key for 180 ms. After that, you only tap these letters. Choose a click key that your firmware sends when you hold it. Read [Move the target](guide.md#move-the-target).

## Colemak, Dvorak and other layouts

**Layout set in macOS.** Do nothing. Arpino uses key positions, so the grid stays on your home row. The labels show the names of your layout.

**Layout set in the firmware.** The keyboard sends other key codes, so the 16 grid keys are not together on your hand. Change them in **Settings → Shortcuts → Grid keys**, or change `grid.keys` in the [settings file](configuration.md#grid). Write the 16 keys as four rows of four, in the order that you want. This example is for Colemak:

```jsonc
{
  "grid": { "keys": ["A R S T", "D H N E", "I O Q W", "F P G J"] },
  // N is a grid key here, so another key has to right-click.
  "actions": { "rightClick": "K" }
}
```

Rows, columns, small cells and Quick Mode labels all use this order.

The keys of Free Mode are not together on your hand either. Change them in **Settings → Shortcuts → Free Mode keys**. For [Nudge](guide.md#move-the-target), only the arrow keys help here, because its letters are always W, A, S and D.

The grid accepts letters, digits and the punctuation keys. It does not accept a key that already has a job there:

- B, C, M, `[` and `]` have a fixed job.
- Z, N, X, V and U have a job that you can move to another key in **Settings → Shortcuts**.

## Small keyboards

- **Page Up and Page Down** can be Fn+Up and Fn+Down. You can also give their jobs to other keys in **Settings → Shortcuts → Action keys**. Free keys are, for example, I, O, P, `'`, `-`, `=`, `\`, the digits and F1 to F20.
- **Arrow keys** make exact steps in the grid, in a drag and in Free Mode. For the grid, W, A, S and D can do this too: turn them on in **Settings → Behavior → Nudge**.
- **No right Option key**, for example on a Japanese MacBook: choose another key for Quick Mode in **Settings → Shortcuts**.
- **A menu bar icon that you cannot reach with the keyboard:** press ⌃F8, or Fn+⌃F8.

## Encoders

An encoder that sends mouse wheel codes scrolls at any time without Arpino. In QMK, these codes are `MS_WHLU` and `MS_WHLD`, and they need `MOUSEKEY_ENABLE = yes` in `rules.mk`. If Quick Mode is open, its labels come back when the page stands still. In Free Mode, the encoder can also send M and `,`: each press scrolls 3 lines, however short it is.
