import test from "node:test";
import assert from "node:assert/strict";
import { interlockInitial, toggleGate, pressKey, releaseKey, cancelPress, testPress, pressStop, firstShut, interlockReadout, interlockMessage, GATES } from "../interlock.mjs";

test("Gate 1 starts shut in this first-use example", () => {
  const s = interlockInitial();
  assert.equal(firstShut(s.open), 0);
  assert.equal(testPress(s).clicks, 0);
  assert.equal(testPress(s).result, 0);
  // The gate's words describe this example, not every launch of the app: a saved choice can turn clicks on at launch.
  assert.equal(GATES[0].shut, "Off in this example");
  assert.equal(GATES[0].open, "On in this example");
  for (const gate of GATES) assert.doesNotMatch(gate.open + gate.shut, /launch|session/i);
});

test("a click needs all three gates, and any one blocks it", () => {
  const all = toggleGate(interlockInitial(), 0);
  assert.equal(testPress(all).clicks, 1);
  assert.equal(testPress(all).result, "click");
  for (const index of [0, 1, 2]) {
    const tested = testPress(toggleGate(all, index));
    assert.equal(tested.clicks, 0);
    assert.equal(tested.result, index);
  }
});

test("a press counts only when it completes: once per press, never on the way down, never when cancelled", () => {
  let s = toggleGate(interlockInitial(), 0);
  s = pressKey(s);
  assert.equal(s.clicks, 0, "going down counts nothing");
  assert.equal(pressKey(s), s, "a repeat while down changes nothing");
  s = releaseKey(s);
  assert.equal(s.clicks, 1);
  assert.equal(releaseKey(s), s, "a second release without a press changes nothing");
  // Focus leaves, or the pointer slides off, while the key is down: no test and no click.
  const cancelled = cancelPress(pressKey(s));
  assert.equal(cancelled.clicks, 1);
  assert.equal(cancelled.pressed, false);
  assert.equal(cancelled.result, "click", "the last result stays until the next deliberate action");
  assert.equal(releaseKey(cancelled).clicks, 1);
  assert.equal(testPress(cancelled).clicks, 2);
});

test("gates do not move while the key is down", () => {
  const s = pressKey(interlockInitial());
  assert.equal(toggleGate(s, 0).open[0], false);
  assert.equal(pressStop(s), 0);
});

test("the status names the gate, says what happened and keeps the total until the next action", () => {
  const start = interlockInitial();
  assert.equal(interlockMessage(start), "Gate 1, Pointer Actions, is shut. A test press will stop there.");
  assert.equal(interlockMessage(testPress(start)), "Gate 1, Pointer Actions, is shut. No click. Total clicks 0.");
  const open = toggleGate(start, 0);
  assert.equal(interlockMessage(open), "All gates are open. Choose Test press, or focus the drawing and tap Space.");
  const once = testPress(open);
  assert.equal(interlockMessage(once), "One simulated click. Total clicks 1.");
  // Holding the next press down does not replace the result yet.
  assert.equal(interlockMessage(pressKey(once)), "One simulated click. Total clicks 1.");
  assert.equal(interlockMessage(testPress(toggleGate(once, 2))), "Gate 3, Control still there, is shut. No click. Total clicks 1.");
  // Changing a gate is the next deliberate action: the result gives way to the gates' state.
  assert.equal(interlockMessage(toggleGate(once, 1)), "Gate 2, macOS permission, is shut. A test press will stop there.");
  assert.equal(interlockReadout(start), "gate 1 shut · clicks 0");
});
