// The page's key lists, checked against the app's default settings: a change of
// a default that the page does not follow fails here.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { SX_KEYS } from "../screens.mjs";

const PAGE = readFileSync(new URL("../index.html", import.meta.url), "utf8");
const SCHEMA = JSON.parse(readFileSync(new URL("../../docs/config.schema.json", import.meta.url), "utf8"));
// The default of a setting, such as "actions.click". "drag" can also be null.
const members = (node) => (node.properties ? node : node.anyOf.find((choice) => choice.properties)).properties;
const setting = (path) => path.split(".").reduce((node, name) => members(node)[name], SCHEMA).default;

// The page's words as a reader sees them: tags dropped, entities and spaces normalized.
const plain = (html) => html.replace(/<[^>]+>/g, " ").replace(/&amp;/g, "&").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").replace(/ ([.,])(?= |$)/g, "$1").trim();
const sections = plain([...PAGE.matchAll(/<section class="kx-section"[\s\S]*?<\/section>/g)].map((match) => match[0]).join(" "));
// The key lists under a heading (each heading is there twice: the main list, and "More keys"): key → description.
const keys = (heading) => Object.fromEntries(PAGE.split(/<h3[^>]*>/).slice(1).filter((part) => part.startsWith(heading))
  .flatMap((part) => [...part.split("<h2")[0].matchAll(/<div><dt><kbd>(.*?)<\/kbd><\/dt><dd>(.*?)<\/dd><\/div>/g)])
  .map(([, key, text]) => [key, plain(text)]));
const has = (text) => assert.ok(sections.includes(text), text);
// The examples' run-time data, as the page carries it.
const SX = JSON.parse(PAGE.match(/const SX = (\[[\s\S]*?\]);\n/)[1]);

// Key names as the page prints them.
const PRINTED = { Semicolon: ";", Comma: ",", Period: ".", Slash: "/", PageUp: "Page Up", PageDown: "Page Down" };
const printed = (key) => PRINTED[key] || key;

test("the opening keys are the default taps", () => {
  assert.deepEqual([setting("shortcuts.grid"), setting("shortcuts.quickMode")], ["tap rightCommand", "tap rightOption"]);
  has("Tap Right Command to aim at a spot");
  has("Tap Right Option, and the controls in the front window get short labels.");
  // The examples open with the same keys.
  for (const demo of SX) assert.equal(demo.keys[0].code, demo.id === "quick" ? "AltRight" : "MetaRight", demo.id);
  assert.equal(setting("shortcuts.freeMode"), null);
  has("To start Free Mode from anywhere, give it a shortcut in Settings → Shortcuts.");
  assert.equal(setting("shortcuts.pause"), "control+option+command+P");
  has("Pause The menu bar icon, or ⌃⌥⌘P");
});

test("the grid letters are the default grid, in its order", () => {
  const matrix = setting("grid.keys").join(" ").split(" ").map((key) => (key === "Semicolon" ? ";" : key.toLowerCase()));
  assert.deepEqual(SX_KEYS, matrix);
  // Every grid letter an example asks for is one of them.
  for (const demo of SX) for (const key of demo.keys) if (key.letter) assert.ok(matrix.includes(key.key), `${demo.id} ${key.key}`);
});

test("the keys of Grid and Quick Mode are the defaults", () => {
  const action = (name) => setting(`actions.${name}`);
  const list = keys("In the Grid and Quick Mode");
  assert.match(list[action("click")], /^Click/);
  assert.equal(list[action("doubleClick")], "Double-click");
  assert.equal(list[action("rightClick")], "Right-click");
  assert.equal(list[action("middleClick")], "Middle-click");
  has(`In Quick Mode search, ${action("doubleClick")}, ${action("rightClick")} and ${action("middleClick")} type letters.`);
  assert.match(list[action("confirm")], /^Do the selected action/);
  assert.match(list[printed(action("nextAction"))], /^Change what Return does/);
  assert.match(list[printed(action("nextButton"))], /^Change the button/);
  assert.match(list[action("nextClickCount")], /^Change the click count/);
  assert.deepEqual([setting("drag.key"), setting("drag.gesture")], ["U", "toggle"]);
  assert.match(list.U, /pick up the item .* press U again to drop it/);
  assert.equal(setting("nudge.step"), 1);
  assert.match(list["← ↑ ↓ →"], /by one point, or by ten with Shift/);
  has(`${setting("grid.repeatKey")} repeats the last click.`);
  // These keys have no setting. In the app, `GridKeys` has them.
  for (const key of ["Esc", "Delete", "M", "[ ]", "Tab", "C", "/", "B"]) assert.ok(list[key], key);
});

test("the keys of Free Mode are the defaults", () => {
  const free = (name) => printed(setting(`freeMode.keys.${name}`));
  const list = keys("In Free Mode");
  const pair = (one, two, words) => assert.match(list[`${free(one)} ${free(two)}`], words);
  assert.match(list[["up", "left", "down", "right"].map(free).join(" ")], /up, left, down or right/);
  assert.match(list[free("leftButton")], /^Tap to click/);
  pair("rightButton", "middleButton", /^Right and middle button/);
  pair("backButton", "forwardButton", /^Back and Forward button/);
  pair("scrollUp", "scrollDown", /^Scroll up and down/);
  pair("scrollLeft", "scrollRight", /^Scroll left and right/);
  assert.match(list[free("slow")], /quarter of the speed/);
  assert.match(list[["fast2x", "fast4x", "fast8x"].map(free).join(" ")], /2, 4 or 8 times/);
  assert.match(list[setting("drag.key")], /^Pick up the item/);
  for (const key of ["Return", "Esc", "G", "← ↑ ↓ →"]) assert.ok(list[key], key);
  // The example steers with the same keys.
  const demo = SX.find((d) => d.id === "free");
  assert.deepEqual(demo.keys.slice(1, 5).map((k) => k.key || k.act), ["M", free("right"), free("down")].map((k) => k.toLowerCase()).concat("space"));
  assert.equal(demo.steer, 2);
});
