// The Fine aim and Free Mode examples in a real browser.
import test from "node:test";
import assert from "node:assert/strict";
import { SX_DEMOS } from "../screens.mjs";
import { openTab, pageUrl, say, skip, sleep, sx, until } from "./browser.mjs";

// Keyboard practice on the Free Mode example, steered to Play (frame 4).
async function steerToPlay(tab) {
  await tab.click('[data-sx-act="practice"]');
  for (const name of ["3", "Meta", "m", "d", "s"]) await tab.tap(name);
  assert.equal(await sx(tab), "free:4");
}
// Whether the drawn pointer lies inside the close-up's region.
const pointerInCrop = `(() => {
  const panel = [...document.querySelectorAll("[data-sx-demo]")].find((p) => !p.hidden);
  const m = panel.querySelector("[data-sx-ptr]").style.transform.match(/translate\\(([-\\d.]+)px, *([-\\d.]+)px\\)/);
  const [x, y, w, h] = document.querySelector("[data-sx-zoom] svg").getAttribute("viewBox").split(" ").map(Number);
  const px = Number(m[1]), py = Number(m[2]);
  return px >= x && px <= x + w && py >= y && py <= y + h;
})()`;

test("Fine aim accepts J before or after the first outline, and only Space changes the sky", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl());
  const previewDelay = SX_DEMOS.aim.frames[3].waiting.ms;
  const layers = () => tab.evaluate(`[...document.querySelectorAll('[data-sx-demo="aim"] .sx-l.on')].map((el) => el.dataset.l)`);
  const status = () => tab.evaluate(`document.querySelector("[data-sx-status-text]").textContent`);
  try {
    await tab.click('[data-sx-act="practice"]');
    for (const wait of [false, true]) {
      for (const name of ["6", "Enter", "a", "y"]) await tab.tap(name);
      assert.equal(await sx(tab), "aim:3");
      assert.equal(await status(), "Choose a small cell");
      assert.deepEqual(await layers(), ["blue", "fine", "see-fine"]);
      assert.match(await say(tab), /Press J for the upper-right button/);
      if (wait) {
        assert.equal(await until(status, (text) => text !== "Choose a small cell"), "1 of 4 · Tab for next");
        assert.deepEqual(await layers(), ["blue", "target"]);
      }
      await tab.tap("j");
      assert.equal(await sx(tab), "aim:4");
      assert.deepEqual(await layers(), ["blue", "orange-target"]);
      if (!wait) {
        // The late result for AY cannot replace the more precise AYJ.
        await sleep(previewDelay + 250);
        assert.deepEqual(await layers(), ["blue", "orange-target"]);
      }
      assert.equal(await status(), "Target found · Space to click");
      assert.match(await tab.evaluate('document.querySelector("[data-sx-live]").textContent'), /Fine aim example, step 3 of 3.*Press Space\./);
      assert.equal(await tab.evaluate('document.activeElement.matches("[data-kb-stage]")'), true);
      await tab.tap(" ");
      assert.equal(await sx(tab), "aim:5");
      assert.deepEqual(await layers(), ["orange"]);
      assert.equal(await tab.evaluate(pointerInCrop), true);
    }
    for (const name of ["6", "Enter", "a", "y", "Escape"]) await tab.tap(name);
    await sleep(previewDelay + 250);
    assert.equal(await sx(tab), "aim:0");
    assert.equal(await status(), "The overlay is closed.");
    assert.deepEqual(await layers(), ["blue"]);
  } finally { await tab.close(); }
});

test("Fine aim with reduced motion works from the on-screen keys on a phone", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    await tab.send("Emulation.setDeviceMetricsOverride", { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
    await tab.click('[data-sx-tab="5"]');
    for (let i = 0; i < 5; i++) {
      assert.equal(await sx(tab), "aim:" + i);
      const current = '[data-sx-strip="aim"] [aria-current="step"]';
      if (i === 3) {
        assert.equal(await tab.evaluate('document.querySelector("[data-sx-status-text]").textContent'), "1 of 4 · Tab for next");
        assert.equal(await tab.evaluate(`document.querySelector('${current}').innerText`), "J");
      }
      await tab.click(current);
    }
    assert.equal(await sx(tab), "aim:5");
    assert.match(await say(tab), /The sky turns orange/);
    assert.equal(await tab.evaluate("document.documentElement.scrollWidth <= innerWidth"), true);
  } finally { await tab.close(); }
});

test("Free Mode's click needs a fresh Space tap with every direction key up", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    await steerToPlay(tab);
    // Each direction, and two at once, held while Space is tapped: no click.
    for (const held of [["a"], ["w"], ["s"], ["d"], ["a", "w"]]) {
      for (const letter of held) await tab.key("keyDown", letter);
      await tab.tap(" ");
      assert.equal(await sx(tab), "free:4", `${held} held`);
      assert.equal(await say(tab), "Release all direction keys, then tap Space.");
      for (const letter of held) await tab.key("keyUp", letter);
      // The warning goes once the keys are up.
      assert.notEqual(await say(tab), "Release all direction keys, then tap Space.", `${held} released`);
    }
    // Space going down alone is not yet the click.
    await tab.key("keyDown", " ");
    assert.equal(await sx(tab), "free:4");
    await tab.key("keyUp", " ");
    assert.equal(await sx(tab), "free:5", "the click is on the release");
    assert.match(await say(tab), /^Arpino clicks Play/);
  } finally { await tab.close(); }
});

test("a direction key pressed while Space is down cancels the click", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    await steerToPlay(tab);
    await tab.key("keyDown", " ");
    await tab.key("keyDown", "a");
    assert.equal(await say(tab), "Release all direction keys, then tap Space.");
    await tab.key("keyUp", " ");
    assert.equal(await sx(tab), "free:4", "no click on the release");
    await tab.key("keyUp", "a");
    assert.notEqual(await say(tab), "Release all direction keys, then tap Space.");
    // Esc while Space is down cancels it as well, and closes Free Mode.
    await tab.key("keyDown", " ");
    await tab.tap("Escape");
    await tab.key("keyUp", " ");
    assert.equal(await sx(tab), "free:0");
    // Leaving practice while Space is down cancels it.
    await steerToPlay(tab);
    await tab.key("keyDown", " ");
    await tab.evaluate(`document.activeElement.blur()`);
    await tab.key("keyUp", " ");
    assert.equal(await sx(tab), "free:4");
  } finally { await tab.close(); }
});

test("after Esc in Free Mode the close-up shows the pointer where the reader left it", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  try {
    for (const steps of [["m", "d"], ["m", "d", "s"]]) {
      await tab.click('[data-sx-act="practice"]');
      for (const name of ["3", "Meta", ...steps, "Escape"]) await tab.tap(name);
      assert.equal(await sx(tab), "free:0");
      assert.equal(await tab.evaluate(pointerInCrop), true, `after ${steps.join(", ")}`);
    }
  } finally { await tab.close(); }
});
