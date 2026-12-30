// Layout tests: `node --test tests/layout.test.mjs`.
import { test } from "node:test";
import assert from "node:assert/strict";
import { LAYOUTS, capsOf, blockersOf, rowSpan, capFor, layoutForTheme } from "../layout.mjs";

const rowCounts = (id) => LAYOUTS[id].rows.map((row) => row.filter(Array.isArray).length);

test("WK is 61 keys: rows 14/14/13/13/7, every row 15u, no blockers", () => {
  assert.deepEqual(rowCounts("wk"), [14, 14, 13, 13, 7]);
  assert.equal(capsOf("wk").length, 61);
  for (let r = 0; r < 5; r++) assert.equal(rowSpan("wk", r), 15, `row ${r}`);
  assert.deepEqual(blockersOf("wk"), []);
});

test("HHKB is 60: rows 15/14/13/13/5, every row 15u, two 1.5u bottom blockers", () => {
  assert.deepEqual(rowCounts("hhkb"), [15, 14, 13, 13, 5]);
  assert.equal(capsOf("hhkb").length, 60);
  for (let r = 0; r < 5; r++) assert.equal(rowSpan("hhkb", r), 15, `row ${r}`);
  assert.deepEqual(blockersOf("hhkb"), [{ row: 4, x: 0, w: 1.5 }, { row: 4, x: 13.5, w: 1.5 }]);
});

test("exact HHKB identity cues: split Backslash/Delete, Backspace on Q row, short Shift + Fn, 7u space", () => {
  const caps = capsOf("hhkb");
  const at = (code) => caps.find((c) => c.code === code);
  assert.deepEqual([at("Backslash").row, at("Delete").row, at("Delete").x], [0, 0, 14]);
  assert.deepEqual([at("Backspace").row, at("Backspace").w], [1, 1.5]);
  assert.deepEqual([at("CapsLock").row, at("CapsLock").w], [2, 1.75]);
  assert.deepEqual([at("ShiftRight").w, at("Fn").row, at("Fn").x], [1.75, 3, 14]);
  assert.equal(at("Space").w, 7);
  assert.equal(at("ControlLeft"), undefined);
});

test("exact WK bottom row (three keys each side, 1.5/1/1.5 around 7u Space) and split right Shift + Fn above", () => {
  const bottom = capsOf("wk").filter((c) => c.row === 4).map((c) => `${c.code}:${c.w}`);
  assert.deepEqual(bottom, ["ControlLeft:1.5", "MetaLeft:1", "AltLeft:1.5", "Space:7", "AltRight:1.5", "MetaRight:1", "ControlRight:1.5"]);
  const at = (code) => capsOf("wk").find((c) => c.code === code);
  assert.deepEqual([at("Backspace").row, at("Backspace").w, at("Backslash").w, at("ShiftRight").w], [0, 2, 1.5, 1.75]);
  assert.deepEqual([at("Fn").row, at("Fn").w, at("Fn").x], [3, 1, 14], "Fn sits right of the 1.75u right Shift");
  assert.equal(capsOf("wk").filter((c) => c.row === 3).map((c) => c.code).join(), "ShiftLeft,KeyZ,KeyX,KeyC,KeyV,KeyB,KeyN,KeyM,Comma,Period,Slash,ShiftRight,Fn");
});

test("no duplicate codes on either board", () => {
  for (const id of ["wk", "hhkb"]) {
    const codes = capsOf(id).map((c) => c.code);
    assert.equal(new Set(codes).size, codes.length, id);
  }
});

test("codes map to caps with left/right distinction and Esc/Backquote aliases", () => {
  assert.equal(capFor("wk", "ShiftLeft"), "ShiftLeft");
  assert.equal(capFor("wk", "ShiftRight"), "ShiftRight");
  assert.equal(capFor("hhkb", "MetaRight"), "MetaRight");
  assert.equal(capFor("wk", "Backquote"), "Escape");
  assert.equal(capFor("hhkb", "Escape"), "Backquote");
  assert.equal(capFor("hhkb", "ControlLeft"), null, "HHKB has no Control cap: passes through");
  assert.equal(capFor("wk", "Delete"), null);
  assert.equal(capFor("wk", "F5"), null);
  assert.equal(capFor("wk", "ArrowLeft"), null);
  assert.equal(capFor("wk", ""), null);
});

test("theme picks the board", () => {
  assert.equal(layoutForTheme("light"), "wk");
  assert.equal(layoutForTheme("dark"), "hhkb");
});
