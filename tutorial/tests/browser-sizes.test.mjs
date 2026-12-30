// The page in windows of every size, in a real browser: nothing moves, and nothing runs out of its box.
import test from "node:test";
import assert from "node:assert/strict";
import { interlockMessages } from "../figure-interlock.mjs";
import { screensData } from "../figure-screens.mjs";
import { GATES } from "../interlock.mjs";
import { playerPress } from "../player.mjs";
import { openTab, pageUrl, skip, sx, until } from "./browser.mjs";

// Every answer that the page can give to a key, at every step of every example.
function everyAnswer() {
  const demos = screensData(), answers = new Set();
  const actions = [
    ...[..."abcdefghijklmnopqrstuvwxyz;/"].map((key) => ({ type: "key", key })), { type: "key", key: null, elsewhere: true },
    ...["space", "enter", "delete", "forward-delete", "escape"].map((type) => ({ type })),
    ...["MetaRight", "AltRight"].map((code) => ({ type: "open", code })),
    { type: "lone", name: "the left Command key" }, { type: "inert", name: "Caps Lock" },
  ];
  demos.forEach((demo, index) => demo.frames.forEach((_, frame) => {
    for (const action of actions) for (const down of [[], ["w", "a", "s", "d"]]) {
      const { note } = playerPress(demos, { demo: index, frame, playing: false, note: null, rest: null }, action, down);
      if (note) answers.add(note.text);
    }
  }));
  return [...answers];
}

test("nothing on the page moves when its words change, at any width and in both themes", { skip, timeout: 60000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    for (const width of [320, 360, 390, 480, 600, 720, 899, 900, 1024, 1240, 1440, 1920]) {
      await tab.resize(width, 900);
      for (const theme of ["dark", "light"]) {
        const moved = await tab.evaluate(`(() => {
          const find = (selector) => document.querySelector(selector);
          const toggle = find("[data-theme-toggle]");
          if (document.body.dataset.theme !== "${theme}") toggle.click();
          const places = () => ["[data-sx-strip]", '[data-sx-act="next"]', "[data-sx-steps]", "[data-kb-stage]", ".sx-kbnote", "#kx-choice"].map((selector) => Math.round(find(selector).getBoundingClientRect().top + scrollY));
          const first = places(), moved = [];
          const check = (what) => { const now = places(); if (now.join() !== first.join()) moved.push(what + ": " + first + " → " + now); };
          // Every step of every example, outside keyboard practice and in it.
          for (const practice of [false, true]) for (const button of document.querySelectorAll("[data-sx-tab]")) {
            button.click();
            for (let step = 0; step < 9; step++) {
              if (practice) find("[data-kb-stage]").focus({ preventScroll: true }); else document.activeElement.blur();
              check(document.body.dataset.sx + (practice ? " in practice" : ""));
              find('[data-sx-act="next"]').click();
            }
          }
          document.activeElement.blur();
          // The drawing of the checks: each gate shut and open, and a test press after each change.
          const box = find(".kx-gates").closest("details");
          box.open = true;
          const place = () => Math.round(find("#kx-limits").getBoundingClientRect().top + scrollY), start = place();
          for (let turn = 0; turn < 2; turn++) for (const gate of [0, 1, 2]) {
            for (const button of ['[data-gate-toggle="' + gate + '"]', "[data-lock-press]", "[data-lock-press]"]) {
              find(button).click();
              if (place() !== start) moved.push("gate " + (gate + 1) + ", " + button + ": " + start + " → " + place());
            }
          }
          box.open = false;
          return moved;
        })()`);
        assert.deepEqual(moved, [], `${width} ${theme}`);
      }
    }
  } finally { await tab.close(); }
});

test("the room kept for the words that change is enough for each of them, in a column of any width", { skip, timeout: 60000 }, async () => {
  const answers = everyAnswer();
  assert.ok(answers.length > 200);
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    // The letters of the caption are smaller in a narrow window.
    for (const window of [390, 1440]) {
      await tab.resize(window, 900);
      const tooLong = await tab.evaluate(`(() => {
        const rooms = [".sx-saying", ".sx-status .kx-words", ".sx-kblegend"].map((selector) => ({ box: document.querySelector(selector), words: new Set() }));
        ${JSON.stringify(answers)}.forEach((answer) => rooms[0].words.add(answer));
        for (const theme of ["light", "dark"]) {
          if (document.body.dataset.theme !== theme) document.querySelector("[data-theme-toggle]").click();
          for (const practice of [false, true]) for (const button of document.querySelectorAll("[data-sx-tab]")) {
            button.click();
            for (let step = 0; step < 9; step++) {
              if (practice) document.querySelector("[data-kb-stage]").focus({ preventScroll: true }); else document.activeElement.blur();
              rooms.forEach(({ box, words }) => words.add(box.firstElementChild.textContent));
              document.querySelector('[data-sx-act="next"]').click();
            }
          }
        }
        // The drawing of the checks, whose gates can be narrow.
        document.querySelector(".kx-gates").closest("details").open = true;
        rooms.push({ box: document.querySelector(".kx-lock-row .kx-words"), words: ${JSON.stringify(interlockMessages())} });
        document.querySelectorAll(".kx-gates .kx-words").forEach((box, i) => rooms.push({ box, words: ${JSON.stringify(GATES.map((gate) => [gate.open, gate.shut]))}[i] }));
        const tooLong = new Set();
        for (const { box, words } of rooms) {
          const column = document.createElement("div");
          column.style.cssText = "position:absolute;visibility:hidden";
          const [empty, ...copies] = ["", ...words].map((text) => {
            const copy = box.cloneNode(true);
            copy.firstElementChild.textContent = text;
            column.append(copy);
            return copy;
          });
          box.parentElement.append(column);
          for (let width = box.closest(".kx-gates") ? 70 : 230; width <= 700; width++) {
            column.style.width = width + "px";
            const room = empty.offsetHeight;
            copies.filter((copy) => copy.offsetHeight > room).forEach((copy) => tooLong.add(width + ": " + copy.firstElementChild.textContent));
          }
          column.remove();
        }
        return [...tooLong];
      })()`);
      assert.deepEqual(tooLong, [], `window ${window}`);
    }
  } finally { await tab.close(); }
});

test("in a low window, as at a high zoom, the examples play and practice keeps the keyboard in view", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl());
  const top = (selector) => tab.evaluate(`document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect().top`);
  const isInView = (selector) => tab.evaluate(`(() => { const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return r.bottom > 0 && r.top < innerHeight; })()`);
  // The browser tells the page with the next frame what is in view.
  const settle = () => tab.evaluate("new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))");
  try {
    await tab.resize(480, 260);
    await tab.click('[data-sx-act="play"]');
    if (await tab.evaluate(`document.querySelector('[data-sx-act="play"]').textContent`) === "Play") await tab.click('[data-sx-act="play"]');
    // Each part of the examples is enough: the caption with its buttons, the picture, the keyboard.
    for (const part of ["[data-sx-say]", ".sx-demos", "[data-kb-stage]"]) {
      await tab.evaluate(`document.querySelector("${part}").scrollIntoView({ block: "center" })`);
      const before = await sx(tab);
      assert.notEqual(await until(() => sx(tab), (now) => now !== before), before, `${part} alone is in view, and the example plays`);
    }
    // A key in practice counts, and the page stays where it is.
    await tab.send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-motion", value: "reduce" }] });
    await tab.click('[data-sx-tab="0"]');
    await tab.click('[data-sx-act="practice"]');
    await settle();
    assert.equal(await isInView("[data-kb-stage]"), true);
    const place = await top("[data-kb-stage]");
    for (const [name, step] of [["Meta", "grid:1"], ["w", "grid:2"], ["l", "grid:3"]]) {
      await tab.tap(name);
      assert.equal(await sx(tab), step);
      assert.equal(await top("[data-kb-stage]"), place, step);
    }
    // With both the caption and the keyboard scrolled away, a key brings the caption back.
    await tab.evaluate("scrollTo(0, document.documentElement.scrollHeight)");
    assert.equal(await until(() => isInView("[data-kb-stage]"), (isThere) => !isThere), false);
    await settle();
    await tab.tap("x");
    assert.equal(await until(() => isInView("[data-sx-say]"), Boolean), true);
  } finally { await tab.close(); }
});

test("nothing runs off sideways: the modes table, the checks hint and the close-up fit their boxes", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    await tab.evaluate(`document.querySelectorAll("details").forEach((d) => { d.open = true; })`);
    for (const width of [320, 390, 561, 768, 900, 1240, 1280]) {
      await tab.send("Emulation.setDeviceMetricsOverride", { width, height: 900, deviceScaleFactor: 1, mobile: false });
      assert.equal(await until(() => tab.evaluate("innerWidth"), (now) => now === width), width);
      const m = await tab.evaluate(`(() => {
        const table = document.querySelector(".kx-table");
        const hint = document.querySelector('.kx-fold .iso-plate-corner[data-corner="hint"]').getBoundingClientRect();
        const plate = document.querySelector(".kx-fold .iso-plate").getBoundingClientRect();
        return { table: [table.scrollWidth, table.clientWidth], hint: hint.right, plate: plate.right, page: [document.documentElement.scrollWidth, innerWidth], zoom: document.querySelector("[data-sx-zoom] svg").getBoundingClientRect().width };
      })()`);
      assert.ok(m.table[0] <= m.table[1], `${width}: the modes table fits (${m.table})`);
      assert.ok(m.hint <= m.plate + 0.5, `${width}: the checks hint stays in its plate (${m.hint} > ${m.plate})`);
      assert.ok(m.page[0] <= m.page[1], `${width}: no sideways page scroll (${m.page})`);
      if (width <= 480) {
        const buttons = await tab.evaluate(`[...document.querySelectorAll("[data-sx-tab]")].map((button) => {
          const { top, width, height } = button.getBoundingClientRect();
          return { top, width, height, fits: button.scrollWidth <= button.clientWidth };
        })`);
        assert.equal(buttons.length, 6);
        for (const [i, button] of buttons.entries()) {
          assert.equal(button.top, buttons[i < 3 ? 0 : 3].top);
          assert.ok(button.width >= 44 && button.height >= 44 && button.fits, `${width}: button ${i} fits`);
        }
        assert.ok(buttons[3].top >= buttons[0].top + buttons[0].height);
      }
      if (width >= 900) assert.ok(m.zoom >= 300, `${width}: the close-up is large enough to read (${m.zoom})`);
    }
  } finally { await tab.close(); }
});
