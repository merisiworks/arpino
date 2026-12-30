import test from "node:test";
import assert from "node:assert/strict";
import { playerStart, playerStop, playerWants, playerCap, playerAsk, playerPress, playerAuto, playerJump, playerNextDemo, playerStep, playerKeysUp, PLAYER_DONE, PLAYER_RELEASE_SPACE } from "../player.mjs";
import { screensData } from "../figure-screens.mjs";

const demos = screensData();
const at = (id, frame, playing = false) => ({ demo: demos.findIndex((demo) => demo.id === id), frame, playing, note: null, rest: null });
const press = (state, ...actions) => actions.reduce((s, action) => playerPress(demos, s, action), state);
const key = (k) => ({ type: "key", key: k });
const open = (code = "MetaRight") => ({ type: "open", code });
// The action a person would send for a wanted key.
const actionFor = (want) => (want.act === "open" ? open(want.code) : want.act === "key" ? key(want.key) : { type: want.act });

test("it starts on the untouched app when playing, and after the opening tap when not", () => {
  assert.deepEqual(playerStart(true), { demo: 0, frame: 0, playing: true, note: null, rest: null });
  assert.equal(playerStart(false).frame, 1);
});

for (const demo of demos) {
  test(`${demo.id}: pressing each wanted key in turn walks the whole example and stops the playback`, () => {
    let state = at(demo.id, 0, true);
    demo.keys.forEach((want, i) => {
      assert.equal(playerWants(demos, state), want);
      state = playerPress(demos, state, actionFor(want));
      assert.equal(state.frame, i + 1);
      assert.equal(state.playing, false);
      assert.equal(state.note, null);
    });
    assert.equal(playerWants(demos, state), null);
    assert.equal(playerStep(demos, state), demo.steps + 1);
    // Return then moves on to the next example, from its first frame.
    const next = press(state, { type: "enter" });
    assert.deepEqual([next.demo, next.frame], [(state.demo + 1) % demos.length, 0]);
  });
  test(`${demo.id}: the playback presses the same keys and then rolls on to the next example`, () => {
    let state = at(demo.id, 0, true);
    for (const want of demo.keys) {
      const step = playerAuto(demos, state);
      assert.equal(step.pressed, want);
      state = step.state;
      assert.equal(state.playing, true);
    }
    const roll = playerAuto(demos, state);
    assert.equal(roll.pressed, null);
    assert.deepEqual([roll.state.demo, roll.state.frame], [(state.demo + 1) % demos.length, 0]);
  });
}

test("Return stands in for the opening tap, and only for that", () => {
  assert.equal(press(at("grid", 0), { type: "enter" }).frame, 1);
  const stuck = press(at("grid", 1), { type: "enter" });
  assert.equal(stuck.frame, 1);
  assert.equal(stuck.note.text, "This example uses W next. In Arpino, Return would click the center of the display too, by default.");
  // Where that has not been checked against the app, the reply is about this page alone.
  assert.equal(press(at("quick", 1), { type: "enter" }).note.text, "Return doesn't advance this step. Press Q.");
});

test("the wrong opening key is named, and so is any other key tapped on its own", () => {
  const option = press(at("grid", 0), open("AltRight"));
  assert.equal(option.frame, 0);
  assert.equal(option.note.text, "That was Right Option. This one opens with Right Command.");
  assert.equal(press(at("quick", 0), open("MetaRight")).note.text, "That was Right Command. This one opens with Right Option.");
  assert.equal(press(at("quick", 0), open("AltRight")).frame, 1);
  assert.equal(press(at("grid", 0), { type: "lone", name: "Shift" }).note.text, "That was Shift. Tap Right Command, or press Return.");
  // Once the grid is open a lone modifier means nothing and changes nothing.
  const opened = at("grid", 2);
  assert.equal(press(opened, { type: "lone", name: "Shift" }), opened);
  // No claim about the app where none has been checked.
  for (const [id, frame, code] of [["quick", 1, "AltRight"], ["quick", 2, "AltRight"], ["free", 2, "MetaRight"], ["free", 4, "AltRight"]]) {
    assert.match(press(at(id, frame), open(code)).note.text, /^The example is open\. This tap has no effect on this page\. (Press|Hold|Tap) /, `${id} ${frame}`);
  }
  // In the grid a second tap is not nothing: the app opens a grid for the front window.
  for (const [id, frame] of [["grid", 1], ["grid", 2], ["free", 1], ["drag", 1], ["undo", 1], ["undo", 3], ["aim", 4]]) assert.match(press(at(id, frame), open()).note.text, /In Arpino, tapping Right Command again would open a grid for the front window\.$/, `${id} ${frame}`);
  // Each opening key changes to its own mode.
  for (const [id, frame] of [["grid", 1], ["grid", 3], ["undo", 2], ["drag", 3], ["aim", 4]]) assert.match(press(at(id, frame), open("AltRight")).note.text, /In Arpino, tapping Right Option would change to Quick Mode\.$/, `${id} ${frame}`);
  for (const frame of [1, 2]) assert.match(press(at("quick", frame), open()).note.text, /In Arpino, tapping Right Command would change to the grid\.$/);
  assert.equal(press(at("quick", 1), key("/")).note.text, "This example uses Q next. In Arpino, / starts a search by name, but it won’t find the Downloads row.");
});

test("someone who has watched the playback and taps the opening key starts at the open grid", () => {
  const watched = (id, frame) => playerStop(at(id, frame, true));
  assert.equal(watched("grid", 3).playing, false);
  for (const start of [open(), { type: "enter" }]) for (const [id, frame] of [["grid", 1], ["grid", 3], ["drag", 4], ["drag", 6]]) {
    assert.deepEqual(press(watched(id, frame), start), at(id, 1), `${id} ${frame}`);
  }
  assert.deepEqual(press(watched("quick", 2), open("AltRight")), at("quick", 1));
  // Without the playback, the first example shows its open grid at once, and nobody has pressed a key for it.
  assert.deepEqual(press(playerStart(false), open()), at("grid", 1));
  // The wanted key goes on from where the playback was, and a finished example moves on with Return.
  assert.deepEqual(press(watched("grid", 2), key("l")), at("grid", 3));
  assert.deepEqual(press(watched("grid", 4), { type: "enter" }), at("quick", 0));
  // Another key does not begin the example. It gets its answer, and the opening key still counts afterwards.
  for (const action of [open("AltRight"), key("x")]) {
    const answered = press(watched("grid", 3), action);
    assert.equal(answered.frame, 3);
    assert.ok(answered.note.text);
    assert.deepEqual(press(answered, open()), at("grid", 1));
  }
  // After a person's own step, by a key or by a button, the same tap starts nothing.
  assert.equal(press(watched("grid", 1), key("w"), open()).frame, 2);
  assert.equal(press(playerJump(demos, watched("grid", 1), 0, 2), open()).frame, 2);
});

test("a key that prints another letter than on a US keyboard is never given its US name", () => {
  const elsewhere = (letter) => ({ type: "key", key: letter, elsewhere: true });
  const places = "This page uses the key positions of a US keyboard. Press the key in the place of the yellow one.";
  // The French W lies where a US keyboard has Z. In the place of the US W it is the wanted key.
  assert.deepEqual(press(at("grid", 1), elsewhere("z")).note, { kind: "warn", text: places });
  assert.equal(press(at("grid", 1), elsewhere("w")).frame, 2);
  // The place of a sign, as for W on a Dvorak keyboard.
  assert.equal(press(at("grid", 1), elsewhere(null)).note.text, places);
  // Nor does the page say what the app does with a key by its US name.
  assert.match(press(at("quick", 2), key("n")).note.text, /N would right-click here\.$/);
  assert.equal(press(at("quick", 2), elsewhere("n")).note.text, places);
  // Before the first key and after the last one, every letter gets the same answer.
  for (const frame of [0, 4]) assert.deepEqual(press(at("grid", frame), elsewhere("z")), press(at("grid", frame), key("z")));
});

test("the Delete key that deletes forward is not Arpino's Delete", () => {
  const forward = press(at("undo", 2), { type: "forward-delete" });
  assert.equal(forward.frame, 2);
  assert.deepEqual(forward.note, { kind: "warn", text: "That is the other Delete key. Arpino’s Delete is marked “Backspace” on this keyboard." });
});

test("a wrong key never moves on, and says which key is wanted", () => {
  const wrong = press(at("grid", 1), key("x"));
  assert.equal(wrong.frame, 1);
  assert.deepEqual(wrong.note, { kind: "warn", text: "Not X. Press W." });
  assert.equal(press(at("grid", 0), key("w")).note.text, "This example hasn't started yet. Tap Right Command, or press Return.");
  assert.equal(press(at("grid", 0), { type: "delete" }).note.text, "This example hasn't started yet. Tap Right Command, or press Return.");
  assert.equal(press(at("grid", 0), { type: "escape" }).note.text, "This example hasn't started yet. Tap Right Command, or press Return.");
  assert.equal(press(at("grid", 0), { type: "space" }).frame, 0);
  assert.equal(press(at("free", 2), key("s")).note.text, "Not S. Hold D.");
  assert.equal(press(at("quick", 1), { type: "space" }).note.text, "Not Space. Press Q.");
  assert.equal(press(at("grid", 2), { type: "inert", name: "Tab" }).note.text, "Not Tab. Press L.");
  // After the last key nothing clicks twice.
  const done = press(at("grid", 4), { type: "space" });
  assert.equal(done.frame, 4);
  assert.equal(done.note.kind, "info");
  assert.equal(done.note.text, PLAYER_DONE);
  assert.equal(PLAYER_DONE, "Example complete. Choose Next example.");
  assert.equal(press(at("grid", 4), { type: "delete" }).note.text, PLAYER_DONE);
});

test("Delete takes back one grid letter at a time, and nothing else", () => {
  const back = press(at("grid", 2), { type: "delete" });
  assert.equal(back.frame, 1);
  assert.equal(back.note.text, "Taken back. Press W.");
  // After Arpino's move onto Reply the page cannot draw the app's way back
  // (the chosen square, pointer still on Reply), so it says so and stays.
  const moved = press(at("grid", 3), { type: "delete" });
  assert.equal(moved.frame, 3);
  assert.equal(moved.note.text, "This example uses Space next. In Arpino, Delete goes back to the chosen square. The pointer stays on Reply.");
  // The opening tap, a mode key, a pick-up and a finished click cannot be taken back.
  for (const [id, frame] of [["grid", 0], ["grid", 1], ["free", 2], ["free", 3], ["drag", 1], ["drag", 4], ["grid", 4]]) {
    const state = press(at(id, frame), { type: "delete" });
    assert.equal(state.frame, frame, `${id} ${frame}`);
    assert.ok(state.note.text.length > 10);
  }
  // In the Undo example Delete is the wanted key and simply moves on.
  assert.equal(press(at("undo", 2), { type: "delete" }).frame, 3);
  assert.equal(press(at("undo", 2), { type: "delete" }).note, null);
});

test("Esc always gets out, never clicks, and never finishes or undoes anything", () => {
  for (const demo of demos) for (let frame = 1; frame < demo.keys.length; frame++) {
    if (demo.keys[frame].act === "escape") continue;
    const state = press(at(demo.id, frame), { type: "escape" });
    assert.equal(state.frame, 0, `${demo.id} ${frame}`);
    assert.match(state.note.text, demo.held && frame >= demo.held ? /^The card was released at the pointer.* On your Mac, check that it’s free\.$/ : demo.keep && frame >= demo.keep ? /^The overlay closed without a click\. The pointer stayed (where you stopped|on Reply)\.$/ : /^The overlay closed without a click\.$/, `${demo.id} ${frame}`);
    if (demo.keep && frame >= demo.keep) assert.equal(state.rest, frame, `${demo.id} ${frame}`);
  }
  assert.equal(press(at("grid", 0), { type: "escape" }).frame, 0);
  assert.equal(press(at("grid", 4), { type: "escape" }).frame, 0);
  assert.equal(press(at("undo", 3), { type: "escape" }).frame, 4);
});

test("Esc during a drag lets go where the pointer is: the card stays, and so does the pointer", () => {
  const drag = demos.find((demo) => demo.id === "drag");
  assert.equal(drag.held, 4);
  for (const frame of [1, 2, 3]) {
    const closed = press(at("drag", frame), { type: "escape" });
    assert.equal(closed.note.text, "The overlay closed without a click.");
    assert.equal(closed.rest, null);
  }
  for (const frame of [4, 5, 6]) {
    // It must not jump to the dropped-in-Done picture: choosing a square moves nothing until U.
    const released = press(at("drag", frame), { type: "escape" });
    assert.equal(released.frame, 0);
    assert.equal(released.note.text, "The card was released at the pointer, so it’s still in To do. On your Mac, check that it’s free.");
  }
  // The picture goes back to the untouched board, but the pointer rests where it was while the card was held.
  for (const frame of [4, 5, 6]) {
    const released = press(at("drag", frame), { type: "escape" });
    assert.equal(released.rest, drag.held);
    assert.deepEqual(drag.frames[released.rest].ptr, drag.frames[frame].ptr);
    assert.notDeepEqual(drag.frames[released.rest].ptr, drag.frames[0].ptr);
    // A wrong key there keeps it resting; starting the example again, by hand or by the playback, sends it home.
    assert.equal(press(released, key("x")).rest, drag.held);
    assert.equal(press(released, open()).rest, null);
    assert.equal(playerAuto(demos, { ...released, playing: true }).state.rest, null);
    assert.equal(playerJump(demos, released, released.demo, 2).rest, null);
  }
  for (const demo of demos) for (let frame = 0; frame <= demo.keys.length; frame++) assert.doesNotMatch(press(at(demo.id, frame), { type: "escape" }).note?.text || "", /back where|put back|undone/i);
});

test("off the path, a click key, U, M and B are answered with what the app would do", () => {
  const says = (id, frame, action) => { const state = press(at(id, frame), action); assert.equal(state.frame, frame); assert.equal(state.note.kind, "info"); return state.note.text; };
  const space = { type: "space" };
  // A click key works at every step, on the center of what is chosen so far.
  const display = "Space would click the center of the display.";
  const row = "Space would click the center of that row.";
  assert.equal(says("grid", 1, space), `This example uses W next. In Arpino, ${display}`);
  assert.equal(says("grid", 2, space), `This example uses L next. In Arpino, ${row}`);
  assert.equal(says("undo", 1, space), `This example uses D next. In Arpino, ${display}`);
  assert.equal(says("undo", 2, space), `This example uses Delete next. In Arpino, ${row}`);
  assert.equal(says("undo", 3, space), `This example uses Esc next. In Arpino, ${display}`);
  assert.equal(says("free", 1, space), `This example uses M next. In Arpino, ${display}`);
  assert.equal(says("drag", 1, space), `This example uses G next. In Arpino, ${display}`);
  assert.equal(says("drag", 3, space), "This example uses U next. In Arpino, Space would click the center of that square.");
  for (const demo of demos) for (const offers of Object.values(demo.also || {})) assert.doesNotMatch(Object.values(offers).join(" "), /can act at the middle/);
  // In Free Mode, Space is a held mouse button: a tap at rest clicks, with a direction key down it drags.
  for (const [frame, next] of [[2, "D"], [3, "S"]]) assert.equal(says("free", frame, space), `This example uses ${next} next. In Arpino, Space would click at the pointer, once every direction key is up.`);
  // "Holding the item · Tap U to drop it here · Choose the destination, or M for Free Mode".
  assert.equal(says("drag", 4, key("u")), "This example uses H next. In Arpino, U would drop the card at the pointer.");
  assert.equal(says("drag", 5, key("u")), "This example uses W next. In Arpino, U would drop the card in the center of that row.");
  for (const frame of [4, 5, 6]) assert.match(says("drag", frame, key("m")), /In Arpino, M would change to Free Mode with the card still held\.$/);
  // U also works without a chosen spot, and with a row alone.
  assert.equal(says("drag", 1, key("u")), "This example uses G next. In Arpino, U would start a drag here too, and then ask for the item.");
  assert.equal(says("drag", 2, key("u")), "This example uses H next. In Arpino, U would pick up at the center of that row.");
  // "Space to click · Z to double-click · N to right-click · X to middle-click · Return: Click".
  assert.equal(says("quick", 2, { type: "enter" }), "This example uses Space next. In Arpino, Return would click here too, by default.");
  assert.match(says("quick", 2, key("z")), /In Arpino, Z would double-click here\.$/);
  assert.match(says("quick", 2, key("n")), /In Arpino, N would right-click here\.$/);
  assert.match(says("quick", 2, key("x")), /In Arpino, X would middle-click here\.$/);
  // Return does the selected action in a grid, clicks and exits in Free Mode, and never drops a drag.
  assert.equal(says("grid", 3, { type: "enter" }), "This example uses Space next. In Arpino, Return would click here too, by default.");
  for (const frame of [2, 3, 4, 5]) assert.match(says("free", frame, { type: "enter" }), /In Arpino, Return clicks at the pointer and leaves Free Mode so you can type\.$/);
  assert.match(says("quick", 1, key("b")), /In Arpino, B does nothing here\. In a window with checkboxes, it keeps Quick Mode open\.$/);
  for (const frame of [4, 5, 6]) assert.match(says("drag", frame, { type: "enter" }), /In Arpino, U drops the card\. Return does not\.$/);
  // While the card is held, no opening key can leave the button down behind another mode.
  for (const action of [open(), open("AltRight")]) for (const frame of [4, 5, 6]) assert.match(says("drag", frame, action), /In Arpino, the opening keys do nothing while you hold an item\.$/);
  // The wanted key always wins, and none of this applies before the overlay is open.
  assert.equal(press(at("drag", 6), key("u")).frame, 7);
  assert.equal(press(at("quick", 2), space).frame, 3);
  assert.equal(press(at("grid", 0), space).note.kind, "warn");
  for (const demo of demos) {
    assert.equal(demo.also?.[0], undefined);
    for (const [frame, offers] of Object.entries(demo.also || {})) {
      assert.ok(Number(frame) >= 1 && Number(frame) < demo.keys.length, `${demo.id} ${frame}`);
      for (const tail of Object.values(offers)) assert.match(tail, /^\S.{15,}\.$/);
    }
  }
});

test("Esc after steering leaves the pointer where it stopped", () => {
  const free = demos.find((demo) => demo.id === "free");
  assert.equal(free.keep, 3);
  assert.deepEqual(free.frames[2].ptr, free.frames[0].ptr); // nothing has moved before the first direction key
  for (const frame of [3, 4]) {
    const closed = press(at("free", frame), { type: "escape" });
    assert.equal(closed.frame, 0);
    assert.equal(closed.rest, frame);
    assert.notDeepEqual(free.frames[frame].ptr, free.frames[0].ptr);
    assert.equal(closed.note.text, "The overlay closed without a click. The pointer stayed where you stopped.");
    assert.equal(press(closed, open()).rest, null);
  }
  assert.equal(press(at("free", 2), { type: "escape" }).rest, null);
  // Nowhere else has a key of the reader's moved the pointer before the last one.
  // Arpino's own move onto the only button in a square (Grid, frame 3) is the one other early move.
  for (const demo of demos) if (!demo.keep && !demo.held) for (let i = 1; i < demo.keys.length; i++) {
    if (demo.id === "grid" && i === 3) continue;
    assert.deepEqual(demo.frames[i].ptr, demo.frames[0].ptr, `${demo.id} ${i}`);
  }
});

test("the lit cap and the words agree with the wanted key", () => {
  assert.equal(playerCap(null), null);
  assert.equal(playerCap(demos[0].keys[0]), "MetaRight");
  assert.equal(playerCap(demos[1].keys[0]), "AltRight");
  assert.equal(playerCap({ act: "key", key: ";" }), "Semicolon");
  assert.equal(playerCap({ act: "key", key: "w" }), "KeyW");
  assert.equal(playerCap({ act: "delete" }), "Backspace");
  assert.equal(playerCap({ act: "escape" }), "Escape");
  assert.equal(playerCap({ act: "space" }), "Space");
  assert.equal(playerAsk(demos[0].keys[0]), "Tap Right Command, or press Return.");
  assert.equal(playerAsk({ act: "key", cap: "L", hold: true }), "Hold L.");
  assert.equal(playerAsk({ act: "escape" }), "Press Esc.");
  assert.equal(playerAsk({ act: "space", tap: true }), "Tap Space.");
});

test("Back and Next stop at the ends of an example; Next example and Return move on; the opening tap replays a finished one", () => {
  assert.equal(playerJump(demos, at("grid", 0), 0, -1).frame, 0);
  assert.equal(playerJump(demos, at("grid", 4), 0, 5).frame, demos[0].keys.length);
  assert.equal(playerJump(demos, at("grid", 2, true), 1, 0, true).playing, true);
  for (const demo of demos) {
    const index = demos.indexOf(demo);
    const next = playerNextDemo(demos, at(demo.id, 2, true));
    assert.deepEqual(next, { demo: (index + 1) % demos.length, frame: 0, playing: false, note: null, rest: null });
    assert.deepEqual(press(at(demo.id, demo.keys.length), { type: "enter" }), next);
  }
  assert.equal(press(at("grid", 4), open()).frame, 1);
  assert.equal(press(at("grid", 4), open("AltRight")).frame, 4);
});

test("Free Mode waits for a held direction key to come up before the next step", () => {
  // D is still held down when S is pressed: nothing moves, and the reply says why.
  const held = playerPress(demos, at("free", 3), key("s"), ["d"]);
  assert.equal(held.frame, 3);
  assert.deepEqual(held.note, { kind: "warn", text: "Release D before pressing S.", release: true });
  assert.equal(playerPress(demos, at("free", 3), key("s"), []).frame, 4);
  // S still held at Play: Space would drag in Arpino, so it waits too.
  const dragging = playerPress(demos, at("free", 4), { type: "space" }, ["s"]);
  assert.equal(dragging.frame, 4);
  assert.equal(dragging.note.text, "Release all direction keys, then tap Space.");
  assert.equal(playerPress(demos, at("free", 4), { type: "space" }, []).frame, 5);
  // Esc always gets out, held key or not.
  assert.equal(playerPress(demos, at("free", 4), { type: "escape" }, ["s"]).frame, 0);
  // Letters that are not direction keys of the example do not hold anything up.
  assert.equal(playerPress(demos, at("grid", 1), key("w"), ["d", "s"]).frame, 2);
  // A tap on a screen key holds nothing down, so a single tap still shows each movement.
  assert.equal(press(at("free", 2), key("d"), key("s"), { type: "space" }).frame, 5);
});

test("in Free Mode any of W, A, S and D held holds up the next step, not only the scripted ones", () => {
  // Each direction alone, and overlapping directions, at every steering frame that wants a key.
  for (const frame of [2, 3, 4]) {
    const want = playerWants(demos, at("free", frame));
    const action = actionFor(want);
    for (const down of [["w"], ["a"], ["s"], ["d"], ["a", "w"], ["d", "s"]]) {
      const pressedHeld = want.act === "key" ? down.filter((letter) => letter !== want.key) : down;
      if (!pressedHeld.length) continue;
      const held = playerPress(demos, at("free", frame), action, pressedHeld);
      assert.equal(held.frame, frame, `${frame} ${down}`);
      assert.equal(held.note.release, true);
      if (want.act === "space") assert.equal(held.note.text, PLAYER_RELEASE_SPACE);
    }
  }
  // Hold A and tap Space at Play: no click.
  assert.equal(playerPress(demos, at("free", 4), { type: "space" }, ["a"]).frame, 4);
  assert.equal(playerPress(demos, at("free", 4), { type: "space" }, ["w"]).note.text, "Release all direction keys, then tap Space.");
  // Esc is never held up, and Esc as the wanted key is never held up either.
  for (const down of [["a"], ["w", "d"]]) {
    assert.equal(playerPress(demos, at("free", 3), { type: "escape" }, down).frame, 0);
    assert.equal(playerPress(demos, at("free", 5), { type: "escape" }, down).frame, 6);
  }
  // Before Free Mode opens, W, A, S and D are grid letters and hold nothing up.
  assert.equal(playerPress(demos, at("free", 1), key("m"), ["a", "w"]).frame, 2);
});

test("Free Mode's click waits for Space to come up, and the release warning clears when the keys do", () => {
  // Space going down changes nothing; the click is on the way up.
  const down = at("free", 4);
  assert.equal(playerPress(demos, down, { type: "space", phase: "down" }, []), down);
  assert.equal(playerPress(demos, down, { type: "space" }, []).frame, 5);
  // A direction key held as Space goes down: the warning, and no click.
  const warned = playerPress(demos, down, { type: "space", phase: "down" }, ["a"]);
  assert.equal(warned.frame, 4);
  assert.equal(warned.note.text, PLAYER_RELEASE_SPACE);
  // It stays while any direction key is down, and clears once all are up.
  assert.equal(playerKeysUp(demos, warned, ["a"]), warned);
  assert.equal(playerKeysUp(demos, warned, ["a", "w"]), warned);
  assert.deepEqual(playerKeysUp(demos, warned, []), { ...warned, note: null });
  // Other notes are left alone.
  const other = playerPress(demos, down, key("x"));
  assert.equal(playerKeysUp(demos, other, []), other);
  // A Space that is not Free Mode's tap still moves on as it goes down.
  assert.equal(playerPress(demos, at("grid", 3), { type: "space", phase: "down" }, []).frame, 4);
});

test("Free Mode stays open after the click, and Esc leaves it without claiming there was no click", () => {
  const free = demos.find((demo) => demo.id === "free");
  assert.deepEqual(free.keys.map((k) => k.act), ["open", "key", "key", "key", "space", "escape"]);
  assert.deepEqual(free.keys.map((k) => k.cap), ["Right ⌘", "M", "D", "S", "Space", "Esc"]);
  // After the click the music plays, and the overlay is still there. The mark of the start is gone, as in the app.
  assert.deepEqual(free.frames[5].show, ["playing", "free"]);
  assert.deepEqual(free.frames[6].show, ["playing"]);
  const clicked = press(at("free", 4), { type: "space" });
  assert.equal(clicked.frame, 5);
  assert.equal(playerWants(demos, clicked).act, "escape");
  const closed = press(clicked, { type: "escape" });
  assert.equal(closed.frame, 6);
  assert.equal(closed.note, null);
  assert.equal(free.frames[6].say, "Free Mode closes. The music keeps playing.");
  for (const frame of free.frames.slice(5)) assert.doesNotMatch(frame.say, /without a click/);
});

test("the current step is the one the next key belongs to", () => {
  assert.equal(playerStep(demos, at("grid", 0)), 1);
  assert.equal(playerStep(demos, at("grid", 1)), 2);
  assert.equal(playerStep(demos, at("grid", 3)), 3);
  assert.equal(playerStep(demos, at("grid", 4)), 4);
  for (const demo of demos) {
    const steps = demo.keys.map((want) => want.step);
    assert.deepEqual(steps, [...steps].sort((a, b) => a - b));
    assert.deepEqual([...new Set(steps)], Array.from({ length: demo.steps }, (_, i) => i + 1));
  }
});
