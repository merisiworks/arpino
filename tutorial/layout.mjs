// Pure layout data for the two keyboard layouts drawn on the page. Light theme
// shows the silver 60% WK (61 keys: split right Shift + Fn, three 1.5/1/1.5
// keys each side of a 7u Space), dark theme the black 60% HHKB (60 keys
// plus two case blockers). Every row spans 15u. Each cap is keyed by the DOM
// `KeyboardEvent.code` it mirrors; this is an illustration of a layout, not
// hardware detection.

// [code, legend, width in u, role]. role: "alpha" (letters, digits,
// punctuation, Space), "mod" (modifiers), "accent" (blue-gray accent mods on
// the WK). A row item `{ blocker: w }` is filled case, not a key.
const digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].map((d) => [`Digit${d}`, d, 1, "alpha"]);
const letters = (s) => [...s].map((c) => [`Key${c}`, c, 1, "alpha"]);

export const LAYOUTS = {
  wk: {
    name: "Compact keyboard (61 keys)",
    theme: "light",
    rows: [
      [["Escape", "Esc", 1, "accent"], ...digits, ["Minus", "-", 1, "alpha"], ["Equal", "=", 1, "alpha"], ["Backspace", "Backspace", 2, "mod"]],
      [["Tab", "Tab", 1.5, "mod"], ...letters("QWERTYUIOP"), ["BracketLeft", "[", 1, "alpha"], ["BracketRight", "]", 1, "alpha"], ["Backslash", "\\", 1.5, "mod"]],
      [["CapsLock", "Caps", 1.75, "mod"], ...letters("ASDFGHJKL"), ["Semicolon", ";", 1, "alpha"], ["Quote", "'", 1, "alpha"], ["Enter", "Enter", 2.25, "accent"]],
      [["ShiftLeft", "Shift", 2.25, "mod"], ...letters("ZXCVBNM"), ["Comma", ",", 1, "alpha"], ["Period", ".", 1, "alpha"], ["Slash", "/", 1, "alpha"], ["ShiftRight", "Shift", 1.75, "accent"], ["Fn", "Fn", 1, "mod"]],
      [["ControlLeft", "Ctrl", 1.5, "mod"], ["MetaLeft", "Super", 1, "mod"], ["AltLeft", "Alt", 1.5, "mod"], ["Space", "", 7, "alpha"], ["AltRight", "Alt", 1.5, "mod"], ["MetaRight", "Super", 1, "mod"], ["ControlRight", "Ctrl", 1.5, "mod"]],
    ],
    // Physical keys whose DOM code differs from the cap that stands for them.
    aliases: { Backquote: "Escape" },
  },
  hhkb: {
    name: "Compact keyboard (60 keys)",
    theme: "dark",
    rows: [
      [["Backquote", "~", 1, "alpha"], ...digits, ["Minus", "-", 1, "alpha"], ["Equal", "=", 1, "alpha"], ["Backslash", "\\", 1, "alpha"], ["Delete", "Delete", 1, "mod"]],
      [["Tab", "Tab", 1.5, "mod"], ...letters("QWERTYUIOP"), ["BracketLeft", "[", 1, "alpha"], ["BracketRight", "]", 1, "alpha"], ["Backspace", "Backspace", 1.5, "mod"]],
      [["CapsLock", "Caps Lock", 1.75, "mod"], ...letters("ASDFGHJKL"), ["Semicolon", ";", 1, "alpha"], ["Quote", "'", 1, "alpha"], ["Enter", "Enter", 2.25, "mod"]],
      [["ShiftLeft", "Shift", 2.25, "mod"], ...letters("ZXCVBNM"), ["Comma", ",", 1, "alpha"], ["Period", ".", 1, "alpha"], ["Slash", "/", 1, "alpha"], ["ShiftRight", "Shift", 1.75, "mod"], ["Fn", "Fn", 1, "mod"]],
      [{ blocker: 1.5 }, ["MetaLeft", "Code", 1, "mod"], ["AltLeft", "Alt", 1.5, "mod"], ["Space", "", 7, "alpha"], ["AltRight", "Alt", 1.5, "mod"], ["MetaRight", "Code", 1, "mod"], { blocker: 1.5 }],
    ],
    aliases: { Escape: "Backquote" },
  },
};

// HHKB legend colors seen in the photo; others use the default legend ink.
export const HHKB_LEGEND = { Tab: "pink", Backspace: "pink", MetaLeft: "pink", MetaRight: "pink", ShiftLeft: "cyan", ShiftRight: "cyan", CapsLock: "lilac", AltLeft: "lilac", AltRight: "lilac", Enter: "lilac", Fn: "lilac" };

export const layoutForTheme = (theme) => (theme === "light" ? "wk" : "hhkb");

// Flat list of caps with their position in u: { code, legend, w, role, row, x }.
export function capsOf(id) {
  const out = [];
  LAYOUTS[id].rows.forEach((row, r) => {
    let x = 0;
    for (const item of row) {
      if (Array.isArray(item)) {
        const [code, legend, w, role] = item;
        out.push({ code, legend, w, role, row: r, x });
        x += w;
      } else x += item.blocker;
    }
  });
  return out;
}

export function blockersOf(id) {
  const out = [];
  LAYOUTS[id].rows.forEach((row, r) => {
    let x = 0;
    for (const item of row) {
      if (!Array.isArray(item)) out.push({ row: r, x, w: item.blocker });
      x += Array.isArray(item) ? item[2] : item.blocker;
    }
  });
  return out;
}

export const rowSpan = (id, r) => LAYOUTS[id].rows[r].reduce((sum, item) => sum + (Array.isArray(item) ? item[2] : item.blocker), 0);

// The cap a DOM `code` lights on this layout, or null when the board does not
// represent that key (it then passes through untouched).
export function capFor(id, code) {
  if (!code) return null;
  const caps = LAYOUTS[id].rows.flat().filter(Array.isArray).map((c) => c[0]);
  if (caps.includes(code)) return code;
  const alias = LAYOUTS[id].aliases[code];
  return alias && caps.includes(alias) ? alias : null;
}

export const MODIFIER_CODES = ["ShiftLeft", "ShiftRight", "ControlLeft", "ControlRight", "AltLeft", "AltRight", "MetaLeft", "MetaRight", "CapsLock", "Fn"];
