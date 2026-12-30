import test from "node:test";
import assert from "node:assert/strict";
import { runInNewContext } from "node:vm";
import {
  SX_KEYS, SX_FINE, SX_CELL, SX_SCREEN, sxCap, sxLabelAt,
  SX_AIM_AT, SX_SWATCHES, SX_ORANGE,
  SX_REPLY, SX_MAIL_BUTTONS, SX_GRID_TARGET, SX_GRID_AT, SX_QUICK_TARGETS, SX_QUICK_PICK, SX_PLAY, SX_FREE_START, SX_DEMOS, SX_DEMO_ORDER,
  SX_BOARD, SX_DRAG_CARD, SX_DRAG_GAP, SX_DRAG_FROM, SX_DRAG_TO, SX_DRAG_FROM_AT, SX_DRAG_TO_AT, SX_WRONG_ROW, SX_STATUS, sxZoomOn,
} from "../screens.mjs";
import { sceneSvg, screensHtml, screensData, screensLive, keyName } from "../figure-screens.mjs";
import { playerAsk } from "../player.mjs";

const mark = { view: [0, 0, 10, 10], inner: "" };
const keyboard = '<svg class="iso-svg"></svg>';

test("the grid uses the app's sixteen keys, as rows, columns and the fine block", () => {
  assert.equal(SX_KEYS.join(""), "asdfghjkl;qwerty");
  assert.deepEqual(SX_FINE.flat(), SX_KEYS);
  assert.equal(SX_CELL.w * 16, SX_SCREEN.w);
  assert.equal(SX_CELL.h * 16, SX_SCREEN.h);
});

test("a point's three letters are its row, its column and its fine cell", () => {
  assert.deepEqual(sxLabelAt(1, 1).keys, ["a", "a", "a"]);
  assert.deepEqual(sxLabelAt(SX_SCREEN.w - 1, SX_SCREEN.h - 1).keys, ["y", "y", "y"]);
  assert.deepEqual(sxLabelAt(SX_CELL.w * 9 + 1, SX_CELL.h * 2 + SX_CELL.h - 1).keys, ["d", ";", "e"]);
});

test("Grid: two letters select Reply's square, and Reply is the only button in it", () => {
  const { keys, frames } = SX_DEMOS.grid;
  const letters = SX_GRID_AT.keys.slice(0, 2).map(sxCap);
  assert.deepEqual(keys.slice(1, 3).map((key) => key.cap), letters);
  assert.equal(keys[3].act, "space");
  assert.ok(SX_GRID_TARGET.x > SX_REPLY.x && SX_GRID_TARGET.x < SX_REPLY.x + SX_REPLY.w);
  assert.ok(SX_GRID_TARGET.y > SX_REPLY.y && SX_GRID_TARGET.y < SX_REPLY.y + SX_REPLY.h);
  // Arpino moves the pointer only when one control is in the chosen square,
  // so no other button in the drawing may reach into Reply's square.
  const cell = { x: SX_GRID_AT.col * SX_CELL.w, y: SX_GRID_AT.row * SX_CELL.h, w: SX_CELL.w, h: SX_CELL.h };
  const meets = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
  assert.ok(meets(SX_REPLY, cell));
  for (const other of SX_MAIL_BUTTONS) assert.ok(!meets(other, cell), other.label);
  // The two-letter label sits on the button too.
  const chipX = SX_GRID_AT.col * SX_CELL.w + SX_CELL.w / 2;
  assert.ok(chipX > SX_REPLY.x && chipX < SX_REPLY.x + SX_REPLY.w);
  assert.match(frames[1].say, new RegExp(`Reply is under ${letters[0]}${letters[1]}\\.`));
  // The pointer stays put while the grid narrows, then moves onto Reply
  // after the second letter, with nothing clicked until Space.
  for (const i of [1, 2]) assert.deepEqual(frames[i].ptr, frames[0].ptr, `frame ${i}`);
  assert.deepEqual(frames[3].ptr, [SX_GRID_TARGET.x, SX_GRID_TARGET.y]);
  assert.ok(frames[3].show.includes("target") && !frames[3].show.includes("clicked"));
  assert.match(frames[3].say, /No click yet\. Press Space\.$/);
  assert.deepEqual(frames[4].ptr, [SX_GRID_TARGET.x, SX_GRID_TARGET.y]);
  assert.ok(frames[4].show.includes("clicked"));
});

test("Fine aim: four buttons in AY, only the upper-right button at J, and no color change before Space", () => {
  const { keys, frames } = SX_DEMOS.aim;
  assert.deepEqual(keys.map((key) => key.cap), ["Right ⌘", "A", "Y", "J", "Space"]);
  assert.deepEqual(SX_AIM_AT.keys, ["a", "y", "j"]);
  assert.equal(SX_SWATCHES.length, 4);
  for (const { x, y } of SX_SWATCHES) {
    for (const px of [x - 11, x + 11]) for (const py of [y - 7, y + 7]) {
      assert.deepEqual(sxLabelAt(px, py).keys.slice(0, 2), ["a", "y"]);
      for (const { zoom: [left, top, w, h] } of frames) assert.ok(px >= left && px < left + w && py >= top && py < top + h);
    }
  }
  assert.equal(SX_ORANGE.x, Math.max(...SX_SWATCHES.map((s) => s.x)));
  assert.equal(SX_ORANGE.y, Math.min(...SX_SWATCHES.map((s) => s.y)));
  assert.deepEqual(SX_SWATCHES.filter((s) => sxLabelAt(s.x, s.y).keys[2] === "j"), [SX_ORANGE]);
  assert.deepEqual(frames[3].waiting.show, ["blue", "fine", "see-fine"]);
  assert.ok(frames[3].waiting.ms > 0 && frames[3].waiting.ms < frames[3].dwell);
  assert.deepEqual(frames[3].show, ["blue", "target"]);
  assert.equal(frames[3].status, "1 of 4 · Tab for next");
  assert.deepEqual(frames[4].show, ["blue", "orange-target"]);
  assert.equal(frames[4].status, SX_STATUS.target);
  for (const frame of frames.slice(0, -1)) {
    assert.deepEqual(frame.ptr, frames[0].ptr);
    assert.ok(frame.show.includes("blue") && !frame.show.includes("orange"));
  }
  assert.deepEqual(frames[5].ptr, [SX_ORANGE.x, SX_ORANGE.y]);
  assert.deepEqual(frames[5].show, ["orange"]);
});

test("Quick Mode: labels go out in the app's order, top edge, then left edge, then the order found", () => {
  // The rows of the sidebar and of the list lie side by side in this window, so their labels take turns.
  const byKey = SX_QUICK_TARGETS.map((target) => `${sxCap(target.key)}:${target.id}`);
  assert.deepEqual(byKey, ["A:back", "S:share", "D:search", "F:close", "G:minimize", "H:zoom", "J:row0", "K:recents", "L:row1", ";:documents", "Q:downloads", "W:row2", "E:desktop", "R:row3", "T:pictures", "Y:row4"]);
  for (let i = 1; i < SX_QUICK_TARGETS.length; i++) {
    const [a, b] = [SX_QUICK_TARGETS[i - 1], SX_QUICK_TARGETS[i]];
    assert.ok(a.y < b.y || (a.y === b.y && (a.x < b.x || (a.x === b.x && a.ordinal < b.ordinal))), `${a.id} before ${b.id}`);
  }
  // The status line offers / only because a named button (Share) is there; search never reads the Downloads row.
  assert.ok(SX_QUICK_TARGETS.some((target) => target.named));
  assert.ok(!SX_QUICK_PICK.named);
});

test("Quick Mode: every control has its own letter and the caption names the right one", () => {
  const letters = SX_QUICK_TARGETS.map((target) => target.key);
  assert.equal(new Set(letters).size, letters.length);
  assert.deepEqual(letters, SX_KEYS.slice(0, letters.length));
  const cap = sxCap(SX_QUICK_PICK.key);
  assert.match(cap, /^[A-Z]$/);
  assert.equal(SX_DEMOS.quick.keys[1].cap, cap);
  assert.match(SX_DEMOS.quick.frames[1].say, new RegExp(`Downloads is ${cap}\\. Press ${cap}\\.$`));
  for (const i of [1, 2]) assert.deepEqual(SX_DEMOS.quick.frames[i].ptr, SX_DEMOS.quick.frames[0].ptr); // choosing a label moves nothing
  assert.deepEqual(SX_DEMOS.quick.frames.at(-1).ptr, [SX_QUICK_PICK.cx, SX_QUICK_PICK.cy]);
  // A label is on its own control, and no two of them meet.
  const meet = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
  for (const a of SX_QUICK_TARGETS) for (const b of SX_QUICK_TARGETS) assert.equal(meet(a.label, b), a === b, `the label of ${a.id} on ${b.id}`);
  for (const a of SX_QUICK_TARGETS) for (const b of SX_QUICK_TARGETS) if (a !== b) assert.ok(!meet(a.label, b.label), `${a.id} and ${b.id}`);
});

test("Free Mode moves right with D and down with S, ending on Play", () => {
  const { frames, keys } = SX_DEMOS.free;
  assert.deepEqual(keys.slice(2, 4).map((key) => [key.cap, key.hold]), [["D", true], ["S", true]]);
  assert.deepEqual(frames[2].ptr, [SX_FREE_START.x, SX_FREE_START.y]);
  assert.ok(frames[3].ptr[0] > frames[2].ptr[0]);
  assert.equal(frames[3].ptr[1], frames[2].ptr[1]);
  assert.equal(frames[4].ptr[0], frames[3].ptr[0]);
  assert.ok(frames[4].ptr[1] > frames[3].ptr[1]);
  assert.deepEqual(frames[4].ptr, [SX_PLAY.x, SX_PLAY.y]);
  assert.ok(frames[3].glide > 0 && frames[4].glide > 0);
});

test("Drag: two letters and U at each end, and the card moves only on the drop", () => {
  const { keys, frames, held } = SX_DEMOS.drag;
  const inside = (point, box, margin = 6) => point.x > box.x + margin && point.x < box.x + box.w - margin && point.y > box.y + margin && point.y < box.y + box.h - margin;
  assert.ok(inside(SX_DRAG_FROM, SX_DRAG_CARD));
  assert.ok(inside(SX_DRAG_TO, SX_DRAG_GAP));
  // Each end is the middle of the square that its two letters name.
  for (const [point, at] of [[SX_DRAG_FROM, SX_DRAG_FROM_AT], [SX_DRAG_TO, SX_DRAG_TO_AT]]) assert.deepEqual(point, { x: (at.col + 0.5) * SX_CELL.w, y: (at.row + 0.5) * SX_CELL.h });
  // Carried by the spot it was picked up at, the card arrives over the gap, and the board then takes it in.
  const arrives = { x: SX_DRAG_CARD.x + SX_DRAG_TO.x - SX_DRAG_FROM.x, y: SX_DRAG_CARD.y + SX_DRAG_TO.y - SX_DRAG_FROM.y };
  assert.ok(Math.abs(arrives.x - SX_DRAG_GAP.x) <= 12 && Math.abs(arrives.y - SX_DRAG_GAP.y) <= 8);
  assert.equal(SX_BOARD.pitch, SX_CELL.h);
  const [from, to] = [SX_DRAG_FROM_AT, SX_DRAG_TO_AT].map((at) => at.keys.slice(0, 2).map(sxCap));
  assert.deepEqual(keys.map((key) => key.cap), ["Right ⌘", ...from, "U", ...to, "U"]);
  assert.deepEqual(keys.map((key) => Boolean(key.letter)), [false, true, true, false, true, true, false]);
  assert.match(frames[1].say, new RegExp(`Book flights is under ${from.join("")}\\.`));
  assert.match(frames[4].say, new RegExp(`gap in Done is under ${to.join("")}\\.`));
  assert.equal(held, 4);
  assert.equal(keys[held - 1].cap, "U");
  // Held from the pick-up until the drop. The pointer goes to the card only when it is picked up, waits there, and moves on the drop.
  frames.forEach((frame, i) => {
    assert.equal(frame.show.includes("src"), i < held, `card in place ${i}`);
    assert.equal(frame.show.includes("lifted"), i >= held && i < frames.length - 1, `card held ${i}`);
    assert.deepEqual(frame.ptr, i < held ? frames[0].ptr : i < frames.length - 1 ? [SX_DRAG_FROM.x, SX_DRAG_FROM.y] : [SX_DRAG_TO.x, SX_DRAG_TO.y], `pointer ${i}`);
  });
  assert.match(frames[3].say, /Nothing has moved yet\./);
  assert.match(frames[6].say, /The card has not moved yet\./);
  for (const name of ["after", "carried", "landed"]) assert.ok(frames.at(-1).show.includes(name));
  // As long as the card is held, the status line says where U drops it: at the pointer, or at the mark of what is chosen.
  assert.deepEqual(frames.slice(held).map((frame) => frame.status), [SX_STATUS.held, SX_STATUS.aimed, SX_STATUS.aimed, ""]);
  const holding = (place) => `Holding the item · Tap U to drop it ${place} · Choose the destination, or M for Free Mode · Escape releases it here`;
  assert.deepEqual([SX_STATUS.held, SX_STATUS.aimed], [holding("here"), holding("at the mark")]);
});

test("Undo: the wrong row is not Reply's row, and it never reaches a click", () => {
  const { keys, frames } = SX_DEMOS.undo;
  assert.notEqual(SX_WRONG_ROW, sxCap(SX_GRID_AT.keys[0]));
  assert.ok(SX_KEYS.includes(SX_WRONG_ROW.toLowerCase()));
  assert.deepEqual(keys.map((key) => key.act), ["open", "key", "delete", "escape"]);
  assert.match(frames[1].say, new RegExp(`Reply is in row ${sxCap(SX_GRID_AT.keys[0])}\\..*press ${SX_WRONG_ROW}\\.$`));
  assert.deepEqual(frames[1].show, frames[3].show); // Delete brings back exactly the grid that was there
  for (const frame of frames) assert.deepEqual(frame.ptr, frames[0].ptr); // nothing here moves the pointer
  assert.deepEqual(frames.at(-1).show, frames[0].show); // and Esc leaves the app as it was
  for (const frame of frames) assert.ok(!frame.show.includes("clicked"));
});

for (const id of SX_DEMO_ORDER) {
  test(`${id}: one frame after every key, each caption asks for the next key, and every layer named is drawn`, () => {
    const demo = SX_DEMOS[id];
    assert.equal(demo.frames.length, demo.keys.length + 1);
    assert.equal(demo.keys[0].act, "open");
    demo.frames.forEach((frame, i) => {
      assert.ok(frame.say.length > 10 && frame.say.length < 125, frame.say);
      assert.ok(frame.dwell >= 2000);
      const want = demo.keys[i];
      if (!want) return assert.doesNotMatch(frame.say, /\b(Press|Tap|Hold)\b/, "the last caption asks for nothing");
      // The caption ends by asking for the key the example wants next, in the words a wrong key would be answered with.
      const ask = playerAsk(want).replace(", or press Return", "").replace(/\.$/, "");
      const [verb, ...name] = ask.split(" ");
      assert.match(frame.say, new RegExp(`\\b${verb.toLowerCase()} ${name.join(" ")}\\b[^.]*\\.$`, "i"), `${id} frame ${i}: "${frame.say}" should end by asking to ${ask}`);
    });
    const steps = demo.keys.map((key) => key.step);
    assert.deepEqual([...new Set(steps)], demo.steps.map((_, i) => i + 1));
    const svg = sceneSvg(id, mark);
    const drawn = new Set([...svg.matchAll(/data-l="([^"]+)"/g)].map((match) => match[1]));
    const views = demo.frames.flatMap((frame) => frame.waiting ? [frame, frame.waiting] : [frame]);
    for (const view of views) for (const name of view.show) assert.ok(drawn.has(name), `${id}: layer ${name} is not drawn`);
    for (const name of drawn) assert.ok(views.some((view) => view.show.includes(name)), `${id}: layer ${name} is never shown`);
    // The page arrives on the frame after the opening tap, with exactly its layers lit.
    const lit = new Set([...svg.matchAll(/class="sx-l on" data-l="([^"]+)"/g)].map((match) => match[1]));
    assert.deepEqual([...lit].sort(), [...new Set(demo.frames[1].show)].sort());
    assert.doesNotMatch(svg, /NaN|undefined/);
  });
}

test("every example draws its layers directly in a fixed full-screen view", () => {
  for (const id of SX_DEMO_ORDER) {
    const svg = sceneSvg(id, mark);
    assert.ok(svg.startsWith(`<svg class="sx-svg" viewBox="0 0 ${SX_SCREEN.w} ${SX_SCREEN.h}"`));
    assert.doesNotMatch(svg, /data-sx-cam/);
  }
});

test("the page half: six examples, one keyboard, and controls a keyboard or a finger can reach", () => {
  const html = screensHtml({ mark, keyboard });
  const count = SX_DEMO_ORDER.length;
  assert.deepEqual(SX_DEMO_ORDER, ["grid", "quick", "free", "drag", "undo", "aim"]);
  for (const name of ["data-sx-demo=", "data-sx-steps=", "data-sx-tab=", "data-sx-strip="]) assert.equal(html.split(name).length - 1, count, name);
  assert.equal((html.match(/data-sx-demo="\w+" hidden/g) || []).length, count - 1);
  assert.equal((html.match(/role="img" aria-label="[^"]{40,}"/g) || []).length, count);
  assert.equal(html.split("data-kb-stage").length - 1, 1);
  assert.ok(html.includes(keyboard));
  // The examples are not inside a reference section.
  assert.doesNotMatch(html, /kx-section/);
  // One permanent set of playback controls, outside the panels a timer switches.
  for (const act of ["play", "back", "next", "next-demo", "practice"]) assert.equal((html.match(new RegExp(`<button type="button" data-sx-act="${act}"`, "g")) || []).length, 1, act);
  const panels = html.match(/<div class="sx-demo"[\s\S]*?<\/svg><\/div><\/div>/g) || [];
  assert.equal(panels.length, count);
  for (const panel of panels) assert.doesNotMatch(panel, /<button/);
  assert.match(html, /aria-label="Back one key">‹ Back</);
  assert.match(html, /aria-label="Next key">Next ›</);
  assert.match(html, />Practice with my keyboard</);
  // Every key of every example is a real button named by its key, what it does and where it is.
  const keys = SX_DEMO_ORDER.reduce((sum, id) => sum + SX_DEMOS[id].keys.length, 0);
  assert.equal((html.match(/<button type="button" class="sx-key" data-sx-key="\d+" data-state="\w+"( aria-current="step")? aria-label="[^"]+, key \d+ of \d+"/g) || []).length, keys);
  const drag = SX_DEMOS.drag.keys;
  assert.deepEqual([3, 6].map((i) => keyName(drag[i], i, drag.length)), ["U, pick up, key 4 of 7", "U, drop, key 7 of 7"]);
  assert.equal(keyName(SX_DEMOS.grid.keys[0], 0, 4), "Right Command, tap to open the grid, key 1 of 4");
  // A key whose cap prints how to press it says so in its name too.
  const free = SX_DEMOS.free.keys;
  assert.deepEqual(free.slice(0, 4).map((key, i) => keyName(key, i, free.length)), ["Right Command, tap to open the grid, key 1 of 6", "M, Free Mode, key 2 of 6", "D, hold to move right, key 3 of 6", "S, hold to move down, key 4 of 6"]);
  assert.equal(keyName(SX_DEMOS.quick.keys[0], 0, SX_DEMOS.quick.keys.length).split(",").slice(0, 2).join(","), "Right Option, tap to open Quick Mode");
  for (const id of SX_DEMO_ORDER) for (const key of SX_DEMOS[id].keys) if (key.how === "hold" || key.how === "tap") assert.match(keyName(key, 0, 1), new RegExp(`^[^,]+, ${key.how} to `), `${id} ${key.cap}`);
  // Keyboard practice is described by the caption, so focusing it reads the current instruction.
  assert.match(html, /data-kb-stage tabindex="0" role="group" aria-label="[^"]+" aria-describedby="sx-say"/);
  assert.match(html, /<p class="sx-say" id="sx-say" /);
  for (const id of SX_DEMO_ORDER) {
    const names = SX_DEMOS[id].keys.map((key, i, all) => keyName(key, i, all.length));
    assert.equal(new Set(names).size, names.length, `${id}: every key has its own name`);
  }
  // The current key and step say so to assistive technology, not only by color.
  assert.equal((html.match(/data-state="now" aria-current="step"/g) || []).length, count);
  assert.equal((html.match(/data-state="current" aria-current="step"/g) || []).length, count);
  // Each step's title is a native button; the list stays an ordered list.
  const steps = SX_DEMO_ORDER.reduce((sum, id) => sum + SX_DEMOS[id].steps.length, 0);
  assert.equal((html.match(/<li data-sx-step="\d+"[^>]*><button type="button" data-sx-step-go="\d+">/g) || []).length, steps);
  assert.equal((html.match(/<ol class="sx-steps"/g) || []).length, count);
  // One persistent, atomic, polite status outside the panels, and no live region that switches on and off.
  assert.equal((html.match(/role="status" aria-live="polite" aria-atomic="true"/g) || []).length, 1);
  assert.doesNotMatch(html, /aria-live="off"/);
  // The close-up repeats the scene with <use>; the practice surface is named for what it does.
  assert.match(html, /<use href="#sx-scene-grid"\/>/);
  for (const id of SX_DEMO_ORDER) assert.match(sceneSvg(id, mark), new RegExp(`<g id="sx-scene-${id}">`));
  assert.match(html, /aria-label="Keyboard practice\. Press the next key or use the buttons below the picture\. Tab leaves keyboard practice\."/);
  assert.doesNotMatch(html, /https?:\/\//);
  assert.match(html, /<\/p>\n<noscript><p class="sx-before">These examples need JavaScript\.[^<]*<\/p><\/noscript>\n<svg class="sx-defs"/);
  assert.match(html, /<button type="button" data-sx-act="practice">Practice with my keyboard<\/button><span>On a layout other than US, press the key in the place of the yellow one\. /);
});

test("the paragraph after the lede warns about the installed app before any example, and the late warning is gone", () => {
  const html = screensHtml({ mark, keyboard });
  const lede = html.match(/<p class="sx-lede">([\s\S]*?)<\/p>/)[1];
  assert.equal(lede.replace(/<\/?b>/g, ""), "Tap the yellow keys below the picture. Try Grid to click Reply or Fine aim to change the sky in a poster.");
  const warning = html.match(/<p class="sx-before">([\s\S]*?)<\/p>/)[1];
  assert.equal(warning.replace(/<\/?b>/g, ""), "This is a browser simulation of Arpino 1.0 for Mac. It uses the default US keys with Pointer Actions on. If Arpino is running, choose Pause Arpino before you select Practice with my keyboard.");
  assert.ok(html.indexOf("sx-lede") < html.indexOf(warning) && html.indexOf(warning) < html.indexOf("data-sx-tab"));
  assert.doesNotMatch(html, /Press the yellow key on your keyboard|If Arpino is running, use the on-screen keys/);
  assert.match(html, /In keyboard practice, <b>Return<\/b> can replace the opening tap\. Keys <b>1<\/b> to <b>6<\/b> choose an example\./);
  assert.match(html, /These drawings simplify Arpino’s overlay and shorten its messages\. The yellow ring shows where to look\./);
  assert.doesNotMatch(html, /default appearance/);
});

test("the examples describe actions with their Pointer Actions condition", () => {
  const html = screensHtml({ mark, keyboard });
  // No step card or lede promises a click without the condition.
  assert.doesNotMatch(html, /That is a click|just like a mouse|could be any app|works everywhere/);
  for (const id of ["grid", "quick", "free", "drag", "aim"]) assert.match(SX_DEMOS[id].steps.at(-1).text, /^With Pointer Actions on, /);
  for (const id of ["grid", "quick", "free", "drag", "aim"]) assert.match(SX_DEMOS[id].alt, /Pointer Actions (turned on|on)/);
  // Esc is never described as putting something back, and a release is asked for, not promised.
  assert.doesNotMatch(html + JSON.stringify(SX_DEMOS), /puts? (the |it )?(item|card)? ?back|went back/i);
  assert.match(html, /During a drag, Esc asks Arpino to let go at the pointer\. Esc does not undo the drag\. <a href="#kx-release" data-sx-jump>Check that the item is free<\/a>\./);
  assert.doesNotMatch(html + JSON.stringify(SX_DEMOS), /releases the (item|card) (at|where)/);
  assert.match(SX_DEMOS.drag.steps[2].text, /Arpino moves the card to the center of that square and lets go there\. Check that the card is free\.$/);
  // The suggestion is described by what it does. The page does not use the name of its setting, which it explains nowhere.
  assert.equal(SX_DEMOS.grid.steps[1].text, "Arpino looks for controls in this square and outlines the first one. If it is the only one, the pointer goes there when you release the second letter.");
  assert.doesNotMatch(html + JSON.stringify(SX_DEMOS), /Guided|automatic movement/);
  assert.equal(SX_DEMOS.grid.frames[3].say, "Arpino found just one control here. It outlines Reply and moves the pointer there. No click yet. Press Space.");
  assert.equal(SX_DEMOS.grid.steps[0].text, "Letters cover the display that has the pointer.");
  assert.equal(SX_DEMOS.undo.steps[1].text, "Here, Delete removes the row letter and brings back the whole grid.");
  assert.equal(SX_DEMOS.quick.sub, "Labels on controls");
  assert.match(SX_DEMOS.quick.steps[0].text, /^Wait for the labels\. You may see “Loading controls…” while the page moves\./);
});

test("the status lines under the pictures are the app's own words, and the pictures do not draw them", () => {
  assert.equal(SX_STATUS.full, "Type a row key");
  assert.equal(SX_STATUS.row, "Type a column key");
  assert.equal(SX_STATUS.target, "Target found · Space to click");
  assert.equal(SX_STATUS.quick, "/ to search · Tab to choose an area");
  assert.equal(SX_STATUS.typed, "Quick Mode · Typed Q · Space to click · Z to double-click · N to right-click · X to middle-click · Return: Click · Escape to close");
  assert.equal(SX_STATUS.free, "FREE · WASD to move · G for the grid · Escape to close");
  assert.equal(SX_STATUS.square, "Choose a small cell");
  for (const id of SX_DEMO_ORDER) {
    const svg = sceneSvg(id, mark);
    assert.doesNotMatch(svg, /sx-status|data-l="st-/, `${id}: no status drawn in the picture`);
    SX_DEMOS[id].frames.forEach((frame, i) => {
      assert.equal(typeof frame.status, "string", `${id} ${i}`);
      // An overlay that is closed has no status line; one that is open always has one.
      const open = frame.show.some((name) => ["dim", "labels", "row", "row2", "rowbad", "fine", "fine2", "target", "orange-target", "qlabels", "qpick", "free", "lifted"].includes(name));
      assert.equal(Boolean(frame.status), open, `${id} ${i}`);
    });
  }
  assert.deepEqual(SX_DEMOS.grid.frames.map((frame) => frame.status), ["", SX_STATUS.full, SX_STATUS.row, SX_STATUS.target, ""]);
  assert.deepEqual(SX_DEMOS.quick.frames.map((frame) => frame.status), ["", SX_STATUS.quick, SX_STATUS.typed, ""]);
  const quick = sceneSvg("quick", mark);
  assert.ok(quick.includes('class="sx-quick-chip sx-quick-chip-picked"'));
  assert.ok(!quick.includes('data-l="qdim"'));
  // The green outline and the yellow ring each have a dark stroke under them for light windows.
  assert.match(sceneSvg("grid", mark), /class="sx-found-back"[^>]*\/><rect class="sx-found"/);
  assert.equal((sceneSvg("grid", mark).match(/class="sx-see-back"/g) || []).length, (sceneSvg("grid", mark).match(/class="sx-see"/g) || []).length);
});

test("every frame has a close-up inside the screen that shows the part that matters", () => {
  const inside = ([x, y, w, h], px, py) => px >= x && px <= x + w && py >= y && py <= y + h;
  for (const id of SX_DEMO_ORDER) SX_DEMOS[id].frames.forEach((frame, i) => {
    const [x, y, w, h] = frame.zoom;
    assert.equal(w, 2 * h, `${id} ${i}: twice as wide as high`);
    assert.ok(x >= 0 && y >= 0 && x + w <= SX_SCREEN.w && y + h <= SX_SCREEN.h, `${id} ${i}: inside the screen`);
    assert.ok(w <= 320, `${id} ${i}: magnified`);
  });
  // Where a letter is asked for, its label is in the close-up.
  const grid = SX_DEMOS.grid.frames;
  const chip = (at) => [at.col * SX_CELL.w + SX_CELL.w / 2, at.row * SX_CELL.h + SX_CELL.h / 2];
  assert.ok(inside(grid[1].zoom, ...chip(SX_GRID_AT)));
  assert.ok(inside(grid[3].zoom, SX_GRID_TARGET.x, SX_GRID_TARGET.y));
  assert.ok(inside(SX_DEMOS.quick.frames[1].zoom, SX_QUICK_PICK.cx, SX_QUICK_PICK.cy));
  const drag = SX_DEMOS.drag.frames;
  assert.ok(inside(drag[1].zoom, ...chip(SX_DRAG_FROM_AT)));
  assert.ok(inside(drag[3].zoom, SX_DRAG_FROM.x, SX_DRAG_FROM.y));
  assert.ok(drag[3].zoom[2] < 200, "the fine grid's small letters get a closer view");
  assert.ok(inside(drag[4].zoom, ...chip(SX_DRAG_TO_AT)));
  SX_DEMOS.free.frames.forEach((frame) => assert.ok(inside(frame.zoom, ...frame.ptr), "Free Mode's close-up follows the pointer"));
  assert.deepEqual(sxZoomOn(0, 0), [0, 0, 320, 160]);
  assert.deepEqual(sxZoomOn(SX_SCREEN.w, SX_SCREEN.h), [SX_SCREEN.w - 320, SX_SCREEN.h - 160, 320, 160]);
});

test("a physical opening tap requires a short press with no other key or button down", () => {
  const live = screensLive({ demos: screensData(), down: [0.1, 1.9] });
  const start = live.indexOf("const LONE_KEYS");
  const end = live.indexOf("// ---- Buttons and the drawing", start);
  const listeners = new Map();
  const actions = [];
  let practicing = true;
  runInNewContext(live.slice(start, end), {
    document: { addEventListener: (type, listener) => listeners.set(type, listener) },
    dispatch: (action) => actions.push(action.type + ":" + action.code),
    practicing: () => practicing,
  });
  const key = (type, code, timeStamp, flags = {}) =>
    listeners.get(type)({ code, timeStamp, target: {}, ...flags });

  key("keydown", "MetaRight", 100);
  key("keyup", "MetaRight", 450);
  key("keydown", "AltRight", 500);
  key("keyup", "AltRight", 851);
  key("keydown", "MetaRight", 900);
  key("keydown", "KeyA", 925, { metaKey: true });
  key("keyup", "MetaRight", 1000);
  key("keydown", "MetaRight", 1100);
  listeners.get("pointerdown")({ pointerId: 1 });
  key("keyup", "MetaRight", 1200);
  key("keydown", "MetaRight", 1210);
  key("keyup", "MetaRight", 1230);
  listeners.get("pointerup")({ pointerId: 1 });
  key("keydown", "ShiftLeft", 1300, { shiftKey: true });
  key("keydown", "MetaRight", 1350, { shiftKey: true, metaKey: true });
  key("keyup", "MetaRight", 1370, { shiftKey: true });
  key("keyup", "ShiftLeft", 1420);
  key("keydown", "MetaRight", 1500, { ctrlKey: true, metaKey: true });
  key("keyup", "MetaRight", 1520, { ctrlKey: true });
  key("keydown", "KeyA", 1600);
  key("keydown", "AltRight", 1650, { altKey: true });
  key("keyup", "AltRight", 1670);
  key("keyup", "KeyA", 1720);
  key("keydown", "AltRight", 1800, { altKey: true });
  key("keyup", "AltRight", 1900);
  assert.deepEqual(actions, ["open:MetaRight", "open:AltRight"]);
  // Outside keyboard practice a tap reaches nothing, and focus leaving cancels a tap in progress.
  practicing = false;
  key("keydown", "MetaRight", 2000);
  key("keyup", "MetaRight", 2050);
  practicing = true;
  key("keydown", "MetaRight", 2100);
  listeners.get("focusout")({});
  key("keyup", "MetaRight", 2150);
  assert.deepEqual(actions, ["open:MetaRight", "open:AltRight"]);
});

test("a modifier clicked on the drawn keyboard goes the same way as one tapped on a real keyboard", () => {
  const live = screensLive({ demos: screensData(), down: [0.1, 1.9] });
  const click = live.slice(live.indexOf('svg.addEventListener("click"'));
  const lone = click.indexOf('else if (LONE_KEYS[code]) dispatch({ type: "lone", name: LONE_KEYS[code], press: code });');
  const inert = click.indexOf('else dispatch({ type: "inert"');
  assert.ok(lone > 0 && inert > lone, "modifier caps are routed before the generic fallback");
  assert.ok(click.indexOf('code === "MetaRight" || code === "AltRight"') < lone, "the opening keys keep their own route");
  for (const code of ["ShiftLeft", "ShiftRight", "ControlLeft", "ControlRight", "AltLeft", "MetaLeft"]) assert.ok(live.includes(`${code}: "`), code);
});

test("the run-time data carries what the player needs and nothing that draws", () => {
  const data = screensData();
  assert.deepEqual(data.map((demo) => demo.id), SX_DEMO_ORDER);
  for (const demo of data) {
    assert.equal(demo.frames.length, demo.keys.length + 1);
    assert.equal(demo.steps, SX_DEMOS[demo.id].steps.length);
    for (const frame of demo.frames) assert.ok(!("cam" in frame));
    for (const key of demo.keys) assert.ok(key.act && key.cap && key.step);
  }
  const live = screensLive({ demos: data, down: [0.1, 1.9] });
  assert.match(live, /prefers-reduced-motion/);
  assert.doesNotMatch(live, /https?:\/\//);
  assert.doesNotThrow(() => new Function(live));
});
