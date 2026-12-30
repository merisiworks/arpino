import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { capFor, MODIFIER_CODES } from "../layout.mjs";
import { screensData, screensLive } from "../figure-screens.mjs";

// The keyboard practice handler, run on its own with the page's own code.
const source = readFileSync(new URL("../figure-screens.mjs", import.meta.url), "utf8");
const routing = source.match(/(const MODS = new Set\(MODIFIER_CODES\);[\s\S]*?\nfunction onKeyDown\(event\) \{[\s\S]*?\n\})\nfunction onKeyUp/)[1];

function fixture(board, want = null) {
  const actions = [], caps = [], picks = [], probes = [];
  const context = {
    capFor, boardId: () => board, MODIFIER_CODES, SX: screensData(), held: {}, physical: new Set(),
    hold: (cap) => { caps.push(cap); context.physical.add(cap); },
    dispatch: (action, visual, down) => actions.push({ ...action, down: down ? [...down] : undefined }),
    pick: (index) => picks.push(index),
    // The example's state, for Free Mode's Space tap: the player is asked only on the way down.
    state: { demo: 2, frame: 4 },
    playerWants: () => want,
    playerPress: (demos, state, action, down) => { probes.push({ ...action, down: [...down] }); return state; },
    set: () => {}, stopPlayback: () => {},
  };
  runInNewContext(`${routing}\nthis.onKeyDown = onKeyDown; this.pending = () => spaceTap;`, context);
  const press = (code, key, extra = {}) => {
    const event = { code, key, prevented: false, preventDefault() { this.prevented = true; }, ...extra };
    context.onKeyDown(event);
    return event;
  };
  return { actions, caps, picks, probes, press, physical: context.physical, pending: () => context.pending() };
}
const plain = (actions) => JSON.parse(JSON.stringify(actions)); // made in another context, so compared by value

for (const board of ["wk", "hhkb"]) {
  test(`${board}: NumpadEnter, which the drawing does not show, keeps its browser behavior`, () => {
    const f = fixture(board);
    assert.equal(capFor(board, "NumpadEnter"), null);
    const event = f.press("NumpadEnter", "Enter");
    assert.equal(event.prevented, false);
    assert.equal(f.actions.length, 0);
    assert.equal(f.caps.length, 0);
  });
  test(`${board}: Return and Esc reach the example, and Esc keeps its top-left alias on the drawing`, () => {
    const f = fixture(board);
    const enter = f.press("Enter", "Enter");
    assert.equal(enter.prevented, true);
    assert.equal(f.actions[0].type, "enter");
    const escape = f.press("Escape", "Escape");
    assert.equal(escape.prevented, true);
    assert.equal(f.actions[1].type, "escape");
    assert.equal(f.caps.at(-1), board === "hhkb" ? "Backquote" : "Escape");
  });
}

test("letters are read by their US position, as Arpino reads them, on any layout", () => {
  const f = fixture("wk");
  // AZERTY: the key in the W position types "z", but it is still Arpino's W.
  f.press("KeyW", "z");
  // A Greek or Cyrillic layout still names the position.
  f.press("KeyD", "δ");
  f.press("KeyQ", "й");
  f.press("Semicolon", "ö");
  f.press("Slash", "-");
  assert.deepEqual(plain(f.actions).map((action) => action.key), ["w", "d", "q", ";", "/"]);
  // The cap that goes down is the same key.
  assert.deepEqual(f.caps, ["KeyW", "KeyD", "KeyQ", "Semicolon", "Slash"]);
  // Each of them is marked, because it prints something else.
  assert.deepEqual(plain(f.actions).map((action) => action.elsewhere), [true, true, true, true, true]);
});

test("a letter in the place of a US sign gets an answer, and a letter of a US keyboard carries no mark", () => {
  const f = fixture("wk");
  // Dvorak: W, V, Z, S and L. French: M and Ù. German: Ü. The French digit is not a letter and chooses its example.
  for (const [code, key] of [["Comma", "w"], ["Period", "v"], ["Slash", "z"], ["Semicolon", "s"], ["KeyP", "l"], ["Semicolon", "m"], ["Quote", "ù"], ["BracketLeft", "ü"]]) {
    assert.equal(f.press(code, key).prevented, true, code);
  }
  assert.deepEqual(plain(f.actions).map(({ type, key, elsewhere }) => [type, key, elsewhere]), [
    ["key", null, true], ["key", null, true], ["key", "/", true], ["key", ";", true], ["key", "p", true], ["key", ";", true], ["key", null, true], ["key", null, true],
  ]);
  f.press("Digit1", "&");
  assert.deepEqual(f.picks, [0]);
  // A US keyboard, also with Caps Lock.
  const us = fixture("wk");
  for (const [code, key] of [["KeyW", "w"], ["KeyW", "W"], ["Semicolon", ";"], ["Slash", "/"]]) us.press(code, key);
  assert.deepEqual(plain(us.actions).map((action) => action.elsewhere), [false, false, false, false]);
});

test("only Backspace is Arpino's Delete, and the other Delete key gets its own answer", () => {
  const f = fixture("hhkb");
  assert.equal(f.press("Backspace", "Backspace").prevented, true);
  assert.equal(f.press("Delete", "Delete").prevented, true);
  assert.equal(f.press("Delete", "Delete", { repeat: true }).prevented, true);
  assert.deepEqual(plain(f.actions).map((action) => action.type), ["delete", "forward-delete"]);
  // The light keyboard does not have the key, so it keeps its browser behavior there.
  assert.equal(fixture("wk").press("Delete", "Delete").prevented, false);
});

test("other printable keys, modifier combinations and Shift reach nothing", () => {
  const f = fixture("wk");
  for (const [code, key] of [["Period", "."], ["Comma", ","], ["Quote", "'"], ["BracketLeft", "["], ["Digit9", "9"]]) {
    const event = f.press(code, key);
    assert.equal(event.prevented, false, code);
  }
  for (const flag of ["metaKey", "ctrlKey", "altKey", "shiftKey"]) {
    const event = f.press("KeyC", "c", { [flag]: true });
    assert.equal(event.prevented, false, flag);
  }
  assert.equal(f.actions.length, 0);
});

test("text composition and auto-repeat never move an example", () => {
  const f = fixture("wk");
  for (const extra of [{ isComposing: true }, { keyCode: 229 }]) {
    assert.equal(f.press("KeyK", "k", extra).prevented, false);
    assert.equal(f.press("Digit2", "2", extra).prevented, false);
    assert.equal(f.press("Space", " ", extra).prevented, false);
  }
  assert.equal(f.press("KeyK", "Process").prevented, false);
  // A held letter repeats: the page keeps the repeat from typing, but sends nothing.
  assert.equal(f.press("KeyK", "k", { repeat: true }).prevented, true);
  assert.equal(f.press("Space", " ", { repeat: true }).prevented, true);
  assert.equal(f.actions.length, 0);
  assert.equal(f.picks.length, 0);
});

test("Tab and Shift+Tab always leave keyboard practice", () => {
  const f = fixture("hhkb");
  for (const extra of [{}, { shiftKey: true }]) {
    const event = f.press("Tab", "Tab", extra);
    assert.equal(event.prevented, false);
  }
  assert.equal(f.actions.length, 0);
  assert.equal(f.caps.length, 0);
});

test("1 to 6 choose an example; other digits do nothing", () => {
  const f = fixture("wk");
  for (const d of "1234567890") f.press("Digit" + d, d);
  assert.deepEqual(f.picks, [0, 1, 2, 3, 4, 5]);
});

test("Space is sent once per press, with the direction keys that are still down", () => {
  const f = fixture("wk");
  f.physical.add("KeyD");
  f.physical.add("Space");
  f.physical.add("ShiftLeft");
  f.press("Space", " ");
  f.press("Space", " "); // still held: no second press until it comes up
  assert.deepEqual(plain(f.actions), [{ type: "space", down: ["d"] }]);
});

test("Free Mode's Space tap waits for the key-up, and a direction key pressed meanwhile cancels it", () => {
  const tap = { act: "space", tap: true };
  // Space down: the player is asked, nothing is sent, and the tap is pending.
  const f = fixture("wk", tap);
  f.press("Space", " ");
  assert.equal(f.actions.length, 0);
  assert.deepEqual(plain(f.probes), [{ type: "space", phase: "down", down: [] }]);
  assert.equal(f.pending(), "2:4");
  // A direction key while Space is down: no tap, and the player hears Space with that key down.
  f.press("KeyA", "a");
  assert.equal(f.pending(), null);
  assert.deepEqual(plain(f.actions), [{ type: "space", phase: "down", down: ["a"] }]);
  // Any other key cancels it too, and then does its own job.
  const g = fixture("wk", tap);
  g.press("Space", " ");
  g.press("Escape", "Escape");
  assert.equal(g.pending(), null);
  assert.deepEqual(plain(g.actions), [{ type: "escape" }]);
  // A Space that is not Free Mode's tap still goes on its way down.
  const h = fixture("wk", { act: "space" });
  h.press("Space", " ");
  assert.equal(h.pending(), null);
  assert.deepEqual(plain(h.actions), [{ type: "space", down: [] }]);
});

test("keys are handled only on the practice surface: nothing on the page body moves an example or takes focus", () => {
  const live = screensLive({ demos: [], down: [] });
  // The handlers are attached to the stage; the only document-level key listeners are the lone-tap watchers, and they check practicing().
  assert.match(live, /stage\.addEventListener\("keydown", onKeyDown\)/);
  assert.equal((live.match(/document\.addEventListener\("keydown"/g) || []).length, 1);
  assert.equal((live.match(/body\.addEventListener\("key/g) || []).length, 0);
  assert.ok((live.match(/practicing\(\)/g) || []).length >= 2);
  // Nothing takes focus on load or on a key press: only the Practice button and a click on the drawing move focus to it.
  assert.doesNotMatch(live, /autofocus/);
  const focusCalls = [...live.matchAll(/stage\.focus\(/g)].map((match) => live.slice(Math.max(0, match.index - 400), match.index));
  assert.equal(focusCalls.length, 2);
  assert.match(focusCalls[0], /what === "practice"\) \{\s*$/);
  assert.match(focusCalls[1], /svg\.addEventListener\("click"/);
});
