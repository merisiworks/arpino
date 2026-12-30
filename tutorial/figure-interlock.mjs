// Fig 1: an interlock on a bench. A key cap drives a chain of pins down through
// three sliding gates. A shut gate stops the chain; with all three open the last
// pin reaches the contact and the counter needle steps. Motion comes from
// interlock.mjs, so the drawing cannot disagree with the words.
import * as k from "./vendor/anatomy/iso-kit.mjs";
import { GATES, interlockMessage } from "./interlock.mjs";
import { longest } from "./longest.mjs";

const WIDTH = 680;
const HEIGHT = 500;
const PLATE = { x: -96, y: -52, w: 212, d: 116, r: 8 };
const PLATE_H = 10;
const FOOT_H = 4;
const WALL = { x: -56, y: -38, w: 112, d: 7, r: 1 };
const WALL_TOP = 142;
const GATE_Z = [96, 64, 32]; // gate 1 is the top one
const GATE_H = 6;
const GATE = { x: -40, y: -15, w: 92, d: 30, r: 2 };
const SHUT = 20; // how far a gate slides out of line
const TRAVEL = 5; // pin travel for one press
const CONTACT_TOP = 10;
const BRIDGE = { x: -18, y: -31, w: 36, d: 49, r: 3 };
const BRIDGE_Z = 124;
const DIAL = [78, 26];
const DIAL_R = 19;
const DIAL_Z = 3;
const DIAL_H = 11;
const DIAL_TOP = DIAL_Z + DIAL_H;
const STEPS = 20; // needle steps per turn

const P = k.fitProjection(
  [...k.boxCorners(PLATE, -PLATE_H - FOOT_H, 0), [0, 0, 158], [GATE.x + GATE.w + SHUT + 10, 0, 90], [WALL.x, WALL.y, WALL_TOP]],
  WIDTH,
  HEIGHT,
  { pad: 26, azimuth: 42 },
);

const at = (point) => k.iso(point, P);
const S = (paths, style) => k.solidSvg(paths, style);
const L = (d, style) => k.lineSvg(d, style);
const D = (points, style) => k.dotsSvg(points, style);

function base() {
  const out = [`<path class="iso-halo" d="${k.haloOf(PLATE, -PLATE_H - FOOT_H, PLATE_H, P)}"/>`];
  const feet = k.corners(PLATE, 20).sort((a, b) => k.depthOf([a[0], a[1], 0], P) - k.depthOf([b[0], b[1], 0], P));
  for (const [x, y] of feet) {
    out.push(S(k.cylinder(x, y, 6.6, -PLATE_H - FOOT_H, 1.6, P, 28), { tone: "lo" }));
    out.push(S(k.cylinder(x, y, 5, -PLATE_H - FOOT_H + 1.6, FOOT_H - 1.6, P, 28), { tone: "mid" }));
  }
  out.push(S(k.slabOf(PLATE, -PLATE_H, PLATE_H, P, 8, 1.6), { tone: "mid" }));
  out.push(L(k.planOutline(k.insetPlan(PLATE, 5), 0, P), { tone: "lo" }));
  const screws = k.corners(PLATE, 10);
  out.push(L(screws.map(([x, y]) => k.ring(x, y, 2.2, 0, P, 16)).join(""), { tone: "lo" }));
  out.push(D(screws.map(([x, y]) => at([x, y, 0])), { size: 0.5 }));
  // Ruler along the front edge.
  const strip = { x: -84, y: PLATE.y + PLATE.d - 15, w: 136, d: 7, r: 1 };
  out.push(S(k.slabOf(strip, 0, 0.6, P, 3), { tone: "lo", crease: "none" }));
  const ticks = k.topTicks(strip.x + 4, strip.x + strip.w - 4, 4, 5, strip.y + 0.8, 0.6, [2, 3.6], P);
  out.push(L(ticks.minor, { tone: "lo" }), L(ticks.major, { tone: "mid" }));
  out.push(D([at([strip.x + 2, strip.y + 3.5, 0.6]), at([strip.x + strip.w - 2, strip.y + 3.5, 0.6])], { size: 0.45 }));
  // Label plate with engraved rule lines.
  const label = { x: -84, y: -40, w: 22, d: 34, r: 1.4 };
  out.push(S(k.slabOf(label, 0, 0.8, P, 3), { tone: "lo", crease: "none" }));
  out.push(L([-30, -24, -18].map((y) => k.lineOnTop([label.x + 3, y], [label.x + label.w - 3, y], 0.8, P)).join(""), { tone: "faint", free: "both" }));
  out.push(D(k.corners(label, 2).map(([x, y]) => at([x, y, 0.8])), { size: 0.4 }));
  return out.join("");
}

function wall() {
  const out = [];
  out.push(S(k.slabOf({ x: WALL.x - 8, y: WALL.y - 4, w: WALL.w + 16, d: WALL.d + 8, r: 2 }, 0, 4, P, 3, 0.5), { tone: "mid" }));
  out.push(D([[WALL.x - 4, WALL.y + 3.5], [WALL.x + WALL.w + 4, WALL.y + 3.5]].map(([x, y]) => at([x, y, 4])), { size: 0.45 }));
  out.push(S(k.slabOf(WALL, 4, WALL_TOP - 4, P, 3, 0.6), { tone: "mid" }));
  const face = WALL.y + WALL.d;
  // Seams wrap the wall's visible faces at each gate level.
  for (const z of [...GATE_Z.map((g) => g - 6), BRIDGE_Z - 6]) out.push(L(k.sideSeam(WALL, z, P, 3), { tone: "faint" }));
  const bolts = [];
  for (const z of [14, 46, 78, 110, 136]) for (const x of [WALL.x + 6, WALL.x + WALL.w - 6]) bolts.push(at([x, face, z]));
  out.push(D(bolts, { size: 0.45 }));
  return out.join("");
}

function guide(z) {
  const out = [];
  const rail = { x: GATE.x - 3, y: WALL.y + WALL.d, w: GATE.w + 3, d: GATE.y - WALL.y - WALL.d, r: 0.6 };
  out.push(S(k.slabOf(rail, z - 2, GATE_H + 4, P, 2, 0.3), { tone: "mid" }));
  out.push(D([rail.x + 5, rail.x + rail.w - 5].map((x) => at([x, rail.y + rail.d / 2, z + GATE_H + 2])), { size: 0.4 }));
  return out.join("");
}

function gate(index) {
  const z = GATE_Z[index];
  const top = z + GATE_H;
  const out = [];
  out.push(S(k.slabOf(GATE, z, GATE_H, P, 3, 0.5), { tone: "mid" }));
  out.push(L(k.planOutline(k.insetPlan(GATE, 3), top, P, 3), { tone: "faint" }));
  // The bore the pins pass through.
  out.push(L(k.ring(0, 0, 6, top, P, 28), { tone: "mid" }));
  out.push(`<path class="kx-bore" d="${k.onTop(k.circleRing(0, 0, 5, 28), top, P, true)}"/>`);
  // Knob on the free end, and the gate's number engraved beside it.
  const kx = GATE.x + GATE.w - 8;
  out.push(S(k.cylinder(kx, 0, 6.4, top, 5, P, 30), { tone: "hi", crease: "lo" }));
  out.push(L(k.knurl(kx, 0, 6.4, top, top + 5, 34, P), { tone: "lo" }));
  out.push(k.faceTextSvg(k.topMatrix([kx, 2.2], top + 5, P, "x"), String(index + 1), { size: 6.6, tone: "hi", anchor: "middle" }));
  return out.join("");
}

// A pin rests in the gap above its gate. Each is one short rod with a collar.
function pin(z0, z1) {
  const out = [];
  out.push(S(k.cylinder(0, 0, 3.4, z0, z1 - z0, P, 20), { tone: "hi", crease: "none", lit: true }));
  out.push(S(k.cylinder(0, 0, 4.6, z1 - 2.6, 1.6, P, 22), { tone: "hi", crease: "lo" }));
  return out.join("");
}

function helix(z0, z1, r, turns) {
  const count = Math.round(turns * 24);
  const back = [], front = [];
  let run = [], near = null;
  for (let i = 0; i <= count; i++) {
    const a = (i / count) * turns * Math.PI * 2;
    const point = [r * Math.cos(a), r * Math.sin(a), z0 + ((z1 - z0) * i) / count];
    const facing = k.depthOf([Math.cos(a), Math.sin(a), 0], P) > 0;
    const flat = at(point);
    if (near === null) near = facing;
    if (facing !== near) { run.push(flat); (near ? front : back).push(k.pathOf(run)); run = [flat]; near = facing; continue; }
    run.push(flat);
  }
  if (run.length > 1) (near ? front : back).push(k.pathOf(run));
  return { back: back.join(""), front: front.join("") };
}

function bridge() {
  const out = [];
  out.push(S(k.slabOf(BRIDGE, BRIDGE_Z, 6, P, 3, 0.5), { tone: "mid" }));
  out.push(L(k.planOutline(k.insetPlan(BRIDGE, 3), BRIDGE_Z + 6, P, 3), { tone: "faint" }));
  out.push(D([[BRIDGE.x + 5, BRIDGE.y + 5], [BRIDGE.x + BRIDGE.w - 5, BRIDGE.y + 5]].map(([x, y]) => at([x, y, BRIDGE_Z + 6])), { size: 0.45 }));
  out.push(S(k.cylinder(0, 0, 7.6, BRIDGE_Z + 6, 2.4, P, 28), { tone: "mid" }));
  out.push(L(k.ring(0, 0, 4.2, BRIDGE_Z + 8.4, P, 24), { tone: "lo" }));
  return out.join("");
}

const CAP = { x: -13, y: -13, w: 26, d: 26, r: 3.4 };
const CAP_Z = 146;
function plunger() {
  const out = [];
  out.push(S(k.cylinder(0, 0, 3.4, BRIDGE_Z + 8.4, CAP_Z - BRIDGE_Z - 8.4, P, 20), { tone: "hi", crease: "none", lit: true }));
  return out.join("");
}
function cap() {
  const out = [];
  out.push(S(k.slabOf(CAP, CAP_Z, 7, P, 6, 1.2), { tone: "hi", crease: "lo" }));
  out.push(L(k.planOutline(k.insetPlan(CAP, 3.4), CAP_Z + 7, P, 6), { tone: "lo" }));
  out.push(k.faceTextSvg(k.topMatrix([0, 2], CAP_Z + 7, P, "x"), "Space", { size: 5, tone: "hi", anchor: "middle" }));
  return out.join("");
}
// The drawn key goes down under the pointer. An area that stands still takes the presses for it.
function keyArea() {
  const points = [CAP_Z - TRAVEL, CAP_Z + 7].flatMap((z) => k.corners(CAP).map(([x, y]) => at([x, y, z])));
  const [xs, ys] = [0, 1].map((axis) => points.map((point) => point[axis]));
  const [left, top] = [Math.min(...xs), Math.min(...ys)];
  return `<rect data-lock-key x="${left.toFixed(1)}" y="${top.toFixed(1)}" width="${(Math.max(...xs) - left).toFixed(1)}" height="${(Math.max(...ys) - top).toFixed(1)}" fill="none" pointer-events="all"/>`;
}

function contact() {
  const out = [];
  out.push(S(k.slabOf({ x: -14, y: -14, w: 28, d: 28, r: 2 }, 0, 4, P, 3, 0.5), { tone: "mid" }));
  out.push(D(k.corners({ x: -14, y: -14, w: 28, d: 28 }, 3).map(([x, y]) => at([x, y, 4])), { size: 0.4 }));
  out.push(S(k.cylinder(0, 0, 8, 4, 3, P, 28), { tone: "mid" }));
  out.push(S(k.cylinder(0, 0, 5, 7, CONTACT_TOP - 7, P, 24), { tone: "hi", crease: "lo" }));
  return out.join("");
}

function dial() {
  const [x, y] = DIAL;
  const out = [];
  out.push(`<path class="iso-halo" d="${k.haloOf({ x: x - DIAL_R, y: y - DIAL_R, w: DIAL_R * 2, d: DIAL_R * 2, r: DIAL_R }, 0, 0.1, P)}" style="filter:blur(3px)"/>`);
  out.push(S(k.cylinder(x, y, DIAL_R + 2.4, 0, DIAL_Z, P, 56), { tone: "lo" }));
  out.push(S(k.cylinder(x, y, DIAL_R, DIAL_Z, DIAL_H, P, 64, 0.8), { tone: "hi", crease: "lo" }));
  out.push(L(k.knurl(x, y, DIAL_R, DIAL_TOP - 3.4, DIAL_TOP, 80, P, 0.3), { tone: "lo" }));
  out.push(L(k.ring(x, y, DIAL_R - 2.2, DIAL_TOP, P, 64), { tone: "lo" }));
  const ticks = k.radialTicks(x, y, DIAL_R - 3, STEPS, 5, DIAL_TOP, [1.3, 2.8], P);
  out.push(L(ticks.minor, { tone: "lo" }), L(ticks.major, { tone: "mid" }));
  out.push(L(k.ring(x, y, 1.6, DIAL_TOP, P, 16), { tone: "mid" }));
  out.push(k.faceTextSvg(k.topMatrix([x, y + 8.6], DIAL_TOP, P, "x"), "clicks", { size: 2.6, tone: "lo", anchor: "middle" }));
  return out.join("");
}

const needleAt = (step) => {
  const a = (step / STEPS) * Math.PI * 2;
  const [x, y] = DIAL;
  return k.lineOnTop([x - Math.sin(a) * 3.4, y + Math.cos(a) * 3.4], [x + Math.sin(a) * (DIAL_R - 4), y - Math.cos(a) * (DIAL_R - 4)], DIAL_TOP, P);
};

const pinsZ = [
  [GATE_Z[0] + GATE_H + TRAVEL, BRIDGE_Z], // above gate 1
  [GATE_Z[1] + GATE_H + TRAVEL, GATE_Z[0]], // between 1 and 2
  [GATE_Z[2] + GATE_H + TRAVEL, GATE_Z[1]], // between 2 and 3
  [CONTACT_TOP + TRAVEL, GATE_Z[2]], // below gate 3
];

const spring = helix(BRIDGE_Z + 8.4, CAP_Z - 0.4, 5.2, 5);
const wire = k.wireSvg(at([14, 6, 2]), at([DIAL[0], DIAL[1], 0]), { via: [at([40, 6, 0]), at([40, DIAL[1], 0])], tone: "mid", ends: "from" });

const pinGroup = (i) => `<g data-pin="${i}">${pin(pinsZ[i][0], pinsZ[i][1])}</g>`;
const gateGroup = (i) => `<g data-gate="${i}">${gate(i)}</g>`;

export function interlockSvg() {
  return k.figureSvg({
    width: WIDTH,
    height: HEIGHT,
    className: "kx-lock",
    label: "An interlock on a bench. A Space key cap sits on a chain of pins that runs down through three numbered sliding gates to a contact, which is wired to a click counter. A press reaches the contact only when all three gates are in line.",
    body: [
      base(),
      wall(),
      wire,
      dial(),
      contact(),
      pinGroup(3),
      guide(GATE_Z[2]),
      gateGroup(2),
      pinGroup(2),
      guide(GATE_Z[1]),
      gateGroup(1),
      pinGroup(1),
      guide(GATE_Z[0]),
      gateGroup(0),
      pinGroup(0),
      bridge(),
      `<g data-cap>${L(spring.back, { tone: "mid", free: "both" })}${plunger()}${L(spring.front, { tone: "hi", free: "both" })}${cap()}</g>`,
      `<path data-needle class="iso-line" data-tone="lit" data-free="start" d="${needleAt(0)}" style="stroke-width:1.1"/>`,
      `<circle class="kx-contact-glow" data-glow cx="${at([0, 0, CONTACT_TOP])[0].toFixed(1)}" cy="${at([0, 0, CONTACT_TOP])[1].toFixed(1)}" r="7"/>`,
      keyArea(),
    ],
  });
}

export const interlockConstants = () => ({
  X: k.axisVector(P, [1, 0, 0]),
  Z: k.axisVector(P, [0, 0, -1]),
  SHUT,
  TRAVEL,
  STEPS,
  // A needle path for every step, so the page needs no projection code.
  NEEDLE: Array.from({ length: STEPS }, (_, i) => needleAt(i)),
});

export const interlockCss = `
.kx-lock [data-gate],.kx-lock [data-lock-key]{cursor:pointer}
.kx-bore{fill:var(--anatomy-shade-0)}
.kx-contact-glow{fill:var(--anatomy-lit);opacity:0;transition:opacity .28s var(--anatomy-ease)}
.kx-lock[data-struck="true"] .kx-contact-glow{opacity:.55;transition-duration:.04s}
.kx-gates{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin:14px 0 10px}
.kx-gates button{display:grid;gap:2px;text-align:left;padding:8px 10px;line-height:1.3}
.kx-gates b{font:600 12px/1.3 var(--anatomy-mono);color:var(--anatomy-strong)}
.kx-gates span{font-size:12px;color:var(--anatomy-text)}
.kx-gates button[aria-pressed="false"]{border-color:var(--anatomy-lo)}
.kx-lock-row{display:flex;gap:12px;align-items:center;flex-wrap:wrap}
.kx-lock-row .kx-words{flex:1 1 240px;color:var(--anatomy-strong);font-size:15px}
.kx-lock-row p{margin:0}
@media (max-width:560px){.kx-gates{grid-template-columns:1fr}}
`;

// Every message that the drawing can show, with more clicks than anybody makes.
export const interlockMessages = () => [null, "click", 0, 1, 2].flatMap((result) => [null, 0, 1, 2].map((shut) =>
  interlockMessage({ open: GATES.map((_, i) => i !== shut), clicks: 888, pressed: false, result })));

export const interlockControls = () => `<div class="kx-gates" role="group" aria-label="Gates">${GATES.map((gate, i) => `<button type="button" data-gate-toggle="${i}" aria-pressed="false"><b>${i + 1} · ${gate.title}</b><span class="kx-words" data-longest="${longest([gate.open, gate.shut])}"><span data-gate-note></span></span></button>`).join("")}</div>
<div class="kx-lock-row"><div class="kx-words" data-longest="${longest(interlockMessages())}"><p data-lock-said role="status" aria-atomic="true"></p></div><button type="button" data-lock-press>Test press</button></div>`;

export const interlockLive = (values) => `
(() => {
  const C = ${JSON.stringify(values)};
  const figure = document.querySelector(".kx-lock");
  const stage = figure.closest(".iso-stage");
  const plateEl = figure.closest(".iso-plate");
  const readoutEl = plateEl.querySelector("[data-readout]");
  const said = document.querySelector("[data-lock-said]");
  const toggles = [...document.querySelectorAll("[data-gate-toggle]")];
  const pressBtn = document.querySelector("[data-lock-press]");
  const gates = [...figure.querySelectorAll("[data-gate]")].sort((a, b) => a.dataset.gate - b.dataset.gate);
  const pins = [...figure.querySelectorAll("[data-pin]")].sort((a, b) => a.dataset.pin - b.dataset.pin);
  const capEl = figure.querySelector("[data-cap]");
  const needle = figure.querySelector("[data-needle]");
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  let lock = interlockInitial();
  // The cap's travel is drawn separately from the model: a held Space (the
  // model's own press), a pointer held on Test press or on the drawn key, or a
  // short dip after one of these two completes a test.
  let pointerHeld = false, pulse = 0;
  const down = () => lock.pressed || pointerHeld || pulse !== 0;
  const slide = [0, 0, 0].map((_, i) => (lock.open[i] ? 0 : 1));
  const depth = [0, 0, 0, 0, 0]; // cap, then the four pins
  let raf = 0, last = 0, seen = false;
  const moveTo = (el, axis, amount) => el.setAttribute("transform", "translate(" + (axis[0] * amount).toFixed(2) + " " + (axis[1] * amount).toFixed(2) + ")");
  function targets() {
    if (!down()) return [0, 0, 0, 0, 0];
    const shut = pressStop(lock);
    const stop = shut === null ? 4 : shut;
    // The cap and every pin above the shut gate travel. Pins below it stay put.
    return [0, 1, 2, 3, 4].map((i) => (i === 0 || i - 1 < stop ? 1 : 0));
  }
  function frame(now) {
    raf = 0;
    const dt = last ? Math.min((now - last) / 1000, 1 / 30) : 1 / 60;
    last = now;
    let moving = false;
    const follow = (value, goal, tau) => {
      const next = reduce.matches ? goal : value + (goal - value) * (1 - Math.exp(-dt / tau));
      if (Math.abs(goal - next) < 0.004) return goal;
      moving = true;
      return next;
    };
    lock.open.forEach((open, i) => {
      slide[i] = follow(slide[i], open ? 0 : 1, 0.09);
      moveTo(gates[i], C.X, slide[i] * C.SHUT);
    });
    const goals = targets();
    depth.forEach((value, i) => { depth[i] = follow(value, goals[i], goals[i] ? 0.03 : 0.07); });
    moveTo(capEl, C.Z, depth[0] * C.TRAVEL);
    pins.forEach((el, i) => moveTo(el, C.Z, depth[i + 1] * C.TRAVEL));
    if (moving && seen && !document.hidden) raf = requestAnimationFrame(frame); else last = 0;
  }
  const run = () => { if (!raf && !document.hidden) raf = requestAnimationFrame(frame); };
  function paint() {
    toggles.forEach((button, i) => {
      button.setAttribute("aria-pressed", String(lock.open[i]));
      button.querySelector("[data-gate-note]").textContent = lock.open[i] ? GATES[i].open : GATES[i].shut;
    });
    readoutEl.textContent = interlockReadout(lock);
    const text = interlockMessage(lock);
    if (said.textContent !== text) said.textContent = text;
    figure.dataset.struck = String(down() && pressStop(lock) === null);
    needle.setAttribute("d", C.NEEDLE[lock.clicks % C.STEPS]);
    run();
  }
  const toggle = (i) => { lock = toggleGate(lock, i); paint(); };
  toggles.forEach((button, i) => button.addEventListener("click", () => toggle(i)));
  figure.addEventListener("click", (event) => { const gate = event.target.closest("[data-gate]"); if (gate) toggle(Number(gate.dataset.gate)); });
  // Test press, and the key in the drawing: one test per completed activation, by click, Return or Space.
  // A pointer that slides off or is cancelled sends no click and counts nothing.
  for (const key of [pressBtn, figure.querySelector("[data-lock-key]")]) {
    key.addEventListener("click", () => {
      lock = testPress(lock);
      clearTimeout(pulse);
      pulse = setTimeout(() => { pulse = 0; paint(); }, 180);
      paint();
    });
    key.addEventListener("pointerdown", (event) => { if (event.isPrimary && event.button === 0) { pointerHeld = true; paint(); } });
    for (const name of ["pointerup", "pointercancel", "pointerleave"]) key.addEventListener(name, () => { if (pointerHeld) { pointerHeld = false; paint(); } });
  }
  pressBtn.addEventListener("keydown", (event) => { if (event.repeat && (event.key === "Enter" || event.key === " ")) event.preventDefault(); });
  // The focused drawing: Space goes down on key-down and is tested on its own key-up.
  stage.addEventListener("keydown", (event) => {
    if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey || event.isComposing || event.keyCode === 229) return;
    if (event.code === "Space") { event.preventDefault(); if (!event.repeat && !lock.pressed) { lock = pressKey(lock); paint(); } return; }
    const index = /^Digit[1-3]$/.test(event.code) ? Number(event.code.slice(5)) - 1 : -1;
    if (index >= 0) { event.preventDefault(); if (!event.repeat) toggle(index); }
  });
  stage.addEventListener("keyup", (event) => { if (event.code === "Space" && lock.pressed) { lock = releaseKey(lock); paint(); } });
  stage.addEventListener("blur", () => { if (lock.pressed) { lock = cancelPress(lock); paint(); } });
  new IntersectionObserver((entries) => { seen = entries[entries.length - 1].isIntersecting; if (seen) run(); }).observe(stage);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) run(); });
  paint();
})();
`;
