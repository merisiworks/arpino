// The embedded page, the playback and the drawing of the checks in a real browser.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { PAGE, dir, openTab, pageUrl, skip, sx, until } from "./browser.mjs";

const BRIDGE = fileURLToPath(new URL("../embed-height.js", import.meta.url));

test("the checks model counts a simulated click only when a press completes", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl(), { reducedMotion: true });
  const said = () => tab.evaluate(`document.querySelector("[data-lock-said]").textContent`);
  try {
    await tab.evaluate(`[...document.querySelectorAll("details")].at(-1).open = true`);
    await tab.click("[data-lock-press]");
    assert.equal(await said(), "Gate 1, Pointer Actions, is shut. No click. Total clicks 0.");
    await tab.click('[data-gate-toggle="0"]');
    assert.equal(await said(), "All gates are open. Choose Test press, or focus the drawing and tap Space.");
    await tab.click("[data-lock-press]");
    assert.equal(await said(), "One simulated click. Total clicks 1.");
    // In the focused drawing a press goes down on Space and counts on its release.
    await tab.evaluate(`document.querySelector(".kx-lock").closest(".iso-stage").focus()`);
    await tab.key("keyDown", " ");
    assert.equal(await said(), "One simulated click. Total clicks 1.");
    // Leaving before the release cancels it.
    await tab.evaluate(`document.activeElement.blur()`);
    await tab.key("keyUp", " ");
    assert.equal(await said(), "One simulated click. Total clicks 1.");
    await tab.evaluate(`document.querySelector(".kx-lock").closest(".iso-stage").focus()`);
    await tab.tap(" ");
    assert.equal(await said(), "One simulated click. Total clicks 2.");
    // In the drawing, a click or a finger works too: on the key, and on the number of a gate.
    await tab.click("[data-lock-key]");
    assert.equal(await said(), "One simulated click. Total clicks 3.");
    await tab.click('.kx-lock [data-gate="2"] text');
    await tab.click("[data-lock-key]");
    assert.equal(await said(), "Gate 3, Control still there, is shut. No click. Total clicks 3.");
    await tab.click('.kx-lock [data-gate="2"] text');
    // A gate key while the drawing is focused, then a blocked press.
    await tab.tap("2");
    await tab.tap(" ");
    assert.equal(await said(), "Gate 2, macOS permission, is shut. No click. Total clicks 3.");
  } finally { await tab.close(); }
});

test("in a sandboxed frame the height bridge shows the whole page, and the frame grows and shrinks with it", { skip, timeout: 30000 }, async () => {
  const page = readFileSync(PAGE, "utf8").replace("</body>", `<script>${readFileSync(BRIDGE, "utf8")}</script></body>`);
  const harness = join(dir, "frame.html");
  // The same checks the live frame controller makes before it accepts a height.
  writeFileSync(harness, `<!doctype html><meta charset="utf-8"><body style="margin:0"><iframe id="f" sandbox="allow-scripts" style="display:block;width:1240px;height:600px;border:0"></iframe>
<script>const f = document.getElementById("f"); f.srcdoc = ${JSON.stringify(page).replace(/</g, "\\u003c")};
addEventListener("message", (e) => { const d = e.data; if (e.source !== f.contentWindow || e.origin !== "null" || !d || d.type !== "arpino-tutorial:height:v1" || Object.keys(d).length !== 2 || !(d.height >= 320 && d.height <= 30000)) return; f.style.height = Math.ceil(d.height) + "px"; });</script>`);
  const tab = await openTab(pathToFileURL(harness).href, { reducedMotion: true });
  try {
    const child = await until(() => tab.events.find((event) => event.method === "Target.attachedToTarget" && event.params.targetInfo.type === "iframe"), Boolean);
    assert.ok(child, "the sandboxed frame runs in its own process");
    const inner = (expression) => tab.evaluate(expression, child.params.sessionId);
    await until(() => inner("document.readyState"), (state) => state === "complete");
    const frameHeight = () => tab.evaluate(`document.getElementById("f").getBoundingClientRect().height`);
    // Everything fits: the frame does not scroll inside, and the last line is inside it.
    const fits = async (label, frameWidth = 1240) => {
      const [width, scroll, view, lastBottom] = await until(
        () => inner(`[innerWidth, document.scrollingElement.scrollHeight, innerHeight, [...document.querySelectorAll("main li, main p")].at(-1).getBoundingClientRect().bottom + scrollY]`),
        ([width, scroll, view, lastBottom]) => width === frameWidth && scroll <= view + 1 && lastBottom <= view);
      assert.equal(width, frameWidth, `${label}: the width of the frame`);
      assert.ok(scroll <= view + 1, `${label}: no scrolling inside the frame (${scroll} > ${view})`);
      assert.ok(lastBottom <= view, `${label}: the last line is in view (${lastBottom} > ${view})`);
    };
    await fits("closed");
    const closed = await frameHeight();
    await inner(`document.querySelectorAll("details").forEach((d) => { d.open = true; })`);
    await fits("open");
    const open = await frameHeight();
    assert.ok(open > closed + 200, `the frame grew (${closed} → ${open})`);
    await inner(`document.querySelectorAll("details").forEach((d) => { d.open = false; })`);
    assert.equal(await until(frameHeight, (height) => height === closed), closed, "the frame shrank back");
    await fits("closed again");
    // A narrower frame.
    await tab.evaluate(`document.getElementById("f").style.width = "390px"`);
    await fits("390 px", 390);
  } finally { await tab.close(); }
});

test("on the playback's last frame the legend says what comes next, not the key just pressed", { skip, timeout: 30000 }, async () => {
  const tab = await openTab(pageUrl());
  try {
    const legend = () => tab.evaluate(`document.querySelector("[data-sx-kblegend]").textContent`);
    // Play from Music frame 5: the playback presses Esc, then rolls on to the next example.
    await tab.evaluate(`document.querySelector('[data-sx-tab="2"]').click(); document.querySelector('[data-sx-strip="free"] [data-sx-key="4"]').click()`);
    assert.equal(await sx(tab), "free:5");
    await tab.click('[data-sx-act="play"]');
    assert.match(await legend(), /^Next key: Esc/);
    assert.equal(await until(() => sx(tab), (at) => at !== "free:5"), "free:6");
    assert.equal(await legend(), "Example complete. The next example starts automatically.");
    assert.equal(await until(() => sx(tab), (at) => at !== "free:6"), "drag:0");
    assert.match(await legend(), /^Next key: Right Command/);
  } finally { await tab.close(); }
});
