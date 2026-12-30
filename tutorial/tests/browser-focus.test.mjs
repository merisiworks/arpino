// Focus, Tab and keyboard practice in a real browser.
import test from "node:test";
import assert from "node:assert/strict";
import { focusName, openTab, pageUrl, say, skip, sleep, sx, until } from "./browser.mjs";
import { screensData } from "../figure-screens.mjs";

test("nothing takes focus on load, and keys typed outside keyboard practice reach no example", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    assert.equal(await tab.evaluate(focusName), "body");
    const start = await tab.evaluate("document.body.dataset.sx");
    await tab.tap("Meta");
    await tab.tap("w");
    await tab.tap("2");
    assert.equal(await tab.evaluate("document.body.dataset.sx"), start, "the example did not move");
    assert.equal(await tab.evaluate(focusName), "body", "focus did not move");
    // Space keeps its ordinary job of scrolling the page.
    await tab.tap(" ");
    assert.ok(await until(() => tab.evaluate("scrollY"), (y) => y > 0) > 0, "Space scrolled the page");
  } finally { await tab.close(); }
});

test("Shift+Tab retraces Tab exactly through the top of the page, with Shift tapped or held", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    const forward = [];
    for (let i = 0; i < 12; i++) { await tab.tap("Tab"); forward.push(await tab.evaluate(focusName)); }
    // Shift pressed and released before each Tab, as a person often does.
    const fresh = [];
    for (let i = 0; i < 11; i++) {
      await tab.key("keyDown", "Shift", 8);
      await tab.key("keyDown", "Tab", 8); await tab.key("keyUp", "Tab", 8);
      await tab.key("keyUp", "Shift");
      fresh.push(await tab.evaluate(focusName));
    }
    assert.deepEqual(fresh, forward.slice(0, -1).reverse());
    // Back down, then up again with Shift held the whole time.
    for (let i = 0; i < 11; i++) await tab.tap("Tab");
    assert.equal(await tab.evaluate(focusName), forward.at(-1));
    const held = [];
    await tab.key("keyDown", "Shift", 8);
    for (let i = 0; i < 11; i++) { await tab.key("keyDown", "Tab", 8); await tab.key("keyUp", "Tab", 8); held.push(await tab.evaluate(focusName)); }
    await tab.key("keyUp", "Shift");
    assert.deepEqual(held, forward.slice(0, -1).reverse());
  } finally { await tab.close(); }
});

test("in a narrow window Tab goes down the page and never back up", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    for (const width of [390, 720, 899]) {
      await tab.resize(width, 900);
      await tab.evaluate("document.activeElement.blur(); scrollTo(0, 0)");
      await tab.evaluate(`document.querySelector('[data-sx-tab="0"]').focus()`);
      const stops = [];
      for (let i = 0; i < 24; i++) {
        stops.push(await tab.evaluate(`[${focusName}, Math.round(document.activeElement.getBoundingClientRect().bottom + scrollY)]`));
        await tab.tap("Tab");
      }
      assert.ok(stops.some(([name]) => name.startsWith("Keyboard practice")), `${width}: Tab reaches the keyboard`);
      stops.forEach(([name, bottom], i) => { if (i) assert.ok(bottom >= stops[i - 1][1], `${width}: ${name} comes after ${stops[i - 1][0]}`); });
    }
  } finally { await tab.close(); }
});

test("in high contrast the example, the key and the step that count have an outline", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    await tab.send("Emulation.setEmulatedMedia", { features: [{ name: "forced-colors", value: "active" }] });
    const outline = (selector) => tab.evaluate(`getComputedStyle(document.querySelector('${selector}')).outlineStyle`);
    for (const [current, other] of [['[data-sx-tab="0"]', '[data-sx-tab="1"]'], ['[data-sx-key][data-state="now"]', '[data-sx-key][data-state="next"]'], ['[data-sx-step="2"]', '[data-sx-step="3"]']]) {
      assert.deepEqual([await outline(current), await outline(other)], ["solid", "none"], current);
    }
  } finally { await tab.close(); }
});

test("a click on the drawn opening key during the playback begins the example", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { dark: true });
  try {
    assert.equal(await until(() => sx(tab), (now) => now === "grid:2"), "grid:2");
    await tab.click('[data-board="hhkb"] [data-key="MetaRight"]');
    assert.equal(await sx(tab), "grid:1");
    assert.match(await say(tab), /^Letters cover the screen/);
    // From then on the person leads, and the same tap gets an answer.
    await tab.tap("w");
    await tab.tap("Meta");
    assert.equal(await sx(tab), "grid:2");
    assert.match(await say(tab), /^This example uses L next\. In Arpino, tapping Right Command again /);
  } finally { await tab.close(); }
});

test("practice answers a key of another layout without its US name, and the other Delete key with the right one", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true, dark: true });
  const type = async (key, code) => { for (const kind of ["keyDown", "keyUp"]) await tab.send("Input.dispatchKeyEvent", { type: kind, key, code, ...(kind === "keyDown" && key.length === 1 ? { text: key } : {}) }); };
  const places = "This page uses the key positions of a US keyboard. Press the key in the place of the yellow one.";
  try {
    await tab.click('[data-sx-act="practice"]');
    assert.equal(await sx(tab), "grid:1");
    // French, then Dvorak: the key that prints W. After that the key in the place of the yellow one, which prints Z in French.
    for (const [key, code] of [["w", "KeyZ"], ["w", "Comma"]]) {
      await type(key, code);
      assert.equal(await sx(tab), "grid:1");
      assert.equal(await say(tab), places, code);
      await tab.tap("x");
      assert.equal(await say(tab), "Not X. Press W.");
    }
    await type("z", "KeyW");
    assert.equal(await sx(tab), "grid:2");
    // Undo asks for Delete. The dark keyboard has two keys with that meaning, and only Backspace is Arpino's.
    for (const name of ["5", "Meta", "d"]) await tab.tap(name);
    assert.equal(await sx(tab), "undo:2");
    const other = "That is the other Delete key. Arpino’s Delete is marked “Backspace” on this keyboard.";
    await tab.click('[data-board="hhkb"] [data-key="Delete"]');
    assert.deepEqual([await sx(tab), await say(tab)], ["undo:2", other]);
    await tab.tap("x");
    await type("Delete", "Delete");
    assert.deepEqual([await sx(tab), await say(tab)], ["undo:2", other]);
    await tab.click('[data-board="hhkb"] [data-key="Backspace"]');
    assert.equal(await sx(tab), "undo:3");
  } finally { await tab.close(); }
});

test("Practice with my keyboard focuses the drawing, and the keys then play the example", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    await tab.click('[data-sx-act="practice"]');
    assert.equal(await tab.evaluate(`document.activeElement === document.querySelector("[data-kb-stage]")`), true);
    // Without motion the example starts at the open grid.
    assert.equal(await tab.evaluate("document.body.dataset.sx"), "grid:1");
    await tab.tap("w");
    assert.equal(await tab.evaluate("document.body.dataset.sx"), "grid:2");
    assert.match(await tab.evaluate(`document.querySelector("[data-sx-live]").textContent`), /^Grid example, step 2 of \d\. /);
    // Keys 1 to 6 choose an example while practicing.
    await tab.tap("3");
    assert.equal(await tab.evaluate("document.body.dataset.sx"), "free:0");
    // The status line under the picture is real text.
    await tab.tap("Meta");
    await tab.tap("m");
    assert.equal(await tab.evaluate(`document.querySelector("[data-sx-status-text]").textContent`), "FREE · WASD to move · G for the grid · Escape to close");
    // A direction key still held stops the next step until it comes up.
    await tab.key("keyDown", "d");
    await tab.key("keyDown", "s");
    assert.equal(await tab.evaluate(`document.querySelector("[data-sx-say]").textContent`), "Release D before pressing S.");
    await tab.key("keyUp", "s"); await tab.key("keyUp", "d");
    await tab.key("keyDown", "s");
    assert.equal(await tab.evaluate("document.body.dataset.sx"), "free:4");
    await tab.key("keyUp", "s");
    // Tab leaves keyboard practice.
    await tab.tap("Tab");
    assert.equal(await tab.evaluate(`document.activeElement === document.querySelector("[data-kb-stage]")`), false);
  } finally { await tab.close(); }
});

test("choosing an example stops the playback, focus stays put through a full dwell, and Pause stills the ring", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl());
  const playButton = () => tab.evaluate(`document.querySelector('[data-sx-act="play"]').textContent`);
  try {
    assert.equal(await playButton(), "Pause", "plays by default");
    assert.equal(await tab.evaluate(`document.querySelector("section[data-sx]").hasAttribute("data-anim")`), true);
    await tab.click('[data-sx-tab="1"]');
    const at = await tab.evaluate("document.body.dataset.sx");
    assert.equal(at, "quick:0");
    assert.equal(await playButton(), "Play");
    assert.equal(await tab.evaluate(`document.querySelector("section[data-sx]").hasAttribute("data-anim")`), false, "the ring and caret are still");
    // Move to Next and wait longer than any frame's dwell: nothing moves under it.
    const dwell = Math.max(...screensData().flatMap((demo) => demo.frames.map((frame) => frame.dwell))) + 200;
    await tab.evaluate(`document.querySelector('[data-sx-act="next"]').focus()`);
    await sleep(dwell);
    assert.equal(await tab.evaluate("document.body.dataset.sx"), at);
    assert.equal(await tab.evaluate(focusName), "Next key");
    // Play again, then turn on Reduce Motion: the playback stops.
    await tab.click('[data-sx-act="play"]');
    assert.equal(await playButton(), "Pause");
    await tab.send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-motion", value: "reduce" }] });
    assert.equal(await until(playButton, (text) => text === "Play"), "Play");
    const still = await tab.evaluate("document.body.dataset.sx");
    await sleep(dwell);
    assert.equal(await tab.evaluate("document.body.dataset.sx"), still);
  } finally { await tab.close(); }
});

test("keyboard practice reads the current instruction, and leaving it takes back the Return hint", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    // Entering practice at the first grid: the practice group is described by a caption with the next key.
    await tab.click('[data-sx-act="practice"]');
    assert.equal(await tab.evaluate(`document.getElementById(document.activeElement.getAttribute("aria-describedby")).textContent`), await say(tab));
    assert.match(await say(tab), /Press [A-Z;]\./);
    // Finish the Grid example, then press Delete: the caption and status offer Return while practicing.
    await tab.evaluate(`document.querySelector('[data-sx-strip="grid"] [data-sx-key="3"]').click()`);
    await tab.click('[data-sx-act="practice"]');
    const entered = await say(tab);
    await tab.tap("x");
    assert.match(entered, /Example complete\. Choose Next example\. You can also press Return\.$/);
    assert.equal(await say(tab), "Example complete. Choose Next example. You can also press Return.");
    assert.match(await tab.evaluate(`document.querySelector("[data-sx-live]").textContent`), /You can also press Return\./);
    await tab.tap("Tab");
    assert.equal(await tab.evaluate(`document.activeElement === document.querySelector("[data-kb-stage]")`), false);
    assert.doesNotMatch(await say(tab), /press Return/);
    assert.match(await say(tab), /Example complete\. Choose Next example\.$/);
    assert.doesNotMatch(await tab.evaluate(`document.querySelector("[data-sx-live]").textContent`), /press Return/);
  } finally { await tab.close(); }
});
