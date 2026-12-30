// Builds index.html: flat example screens that show what Arpino looks like over
// an app (figure-screens.mjs), with an Anatomy isometric drawing of a Merisi
// Sessanta keyboard beside them. The keyboard's caps go down with every key,
// and its lit cap is the next key to press. Node built-ins only. `node build.mjs`
// writes index.html next to this file; `--out <file>` writes elsewhere.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import * as k from "./vendor/anatomy/iso-kit.mjs";
import * as G from "./vendor/anatomy/lathe.mjs";
import * as A from "./vendor/anatomy/audit.mjs";
import { capsOf, blockersOf, HHKB_LEGEND } from "./layout.mjs";
import { interlockSvg, interlockConstants, interlockCss, interlockControls, interlockLive } from "./figure-interlock.mjs";
import { screensHtml, screensCss, screensData, screensLive } from "./figure-screens.mjs";
import { mark } from "./mark.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const argv = process.argv.slice(2);
const outAt = argv.indexOf("--out");
const OUT = outAt >= 0 ? resolve(argv[outAt + 1]) : join(HERE, "index.html");

// ---- World plan (units ≈ px of the real thing; x, y on the desk, z up) ----
// Sessanta 60% case, from the official published figures
// (merisi.works/collections/merisi-sessanta): typing angle 7.8°, front height
// 19.25 mm, rear height 35.05 mm, width 297.75 mm, depth 111.25 mm, 45°
// chamfers. Scaled so 1u (19.05 mm) = U units. One rigid keyboard frame, tilted
// TILT_DEG so the rear is higher: in it, the constant-thickness upper case
// (tray floor + four chamfered rims, recessed keywell), the caps and the
// rear-center USB-C port. Beneath it a wedge lower case, inset all round so
// the upper case overhangs a recessed shelf, carries it on the pad. The shelf
// inset is not published; SHELF_INSET is illustrative. Plans keep the flat
// (x, y) layout coordinates; local z runs along the keybed normal from the
// upper case's underside.
const U = 16.6;
const MM = U / 19.05;
const TILT_DEG = 7.8;                      // official typing angle
const KB = { x: -(297.75 * MM) / 2, y: 46, w: 297.75 * MM, d: 111.25 * MM, r: 1.5 };
const KB_Z = 1.0;                          // rubber feet under the lower case
const SHELF_INSET = 4 * MM;                // illustrative, not published
const KB_TOP = 19.25 * MM;                 // upper case thickness = official front height
const CAP_BASE = 9.0;                      // unchanged resting cap underside, local z
const PRESS = 2.2;                         // key travel along the keybed normal
const TRAY_TOP = CAP_BASE - PRESS - 0.8;   // recessed floor; 0.8 of switch stem remains exposed at full travel
const CHAMFER = 1.3 * MM;                  // 45° outer and inner rim chamfers
const RIM = { back: (KB.d - U * 5) / 2, front: (KB.d - U * 5) / 2, side: (KB.w - U * 15) / 2 };
const KEYS_X = KB.x + RIM.side;
const KEYS_Y = KB.y + RIM.back;
const ROW_H = [9.0, 8.6, 8.2, 8.0, 7.8];   // sculpted caps above the plate, back row tallest
const PORT = { x: 0, w: 12, z: 4.6, h: 5.2 }; // rear-center USB-C boss on the back of the upper case, local z
const KB_FRONT = KB.y + KB.d;
const TC = Math.cos((TILT_DEG * Math.PI) / 180);
const TS = Math.sin((TILT_DEG * Math.PI) / 180);
// Origin height chosen so the wedge's thin front edge (SHELF_INSET behind the
// front face) is 0.4 thick on its feet.
const KB_OZ = KB_Z + 0.4 - SHELF_INSET * TS;
// The keyboard frame: a is the keybed normal, v runs toward the front along the keybed.
const KF = { o: [0, KB_FRONT, KB_OZ], a: [0, TS, TC], u: [1, 0, 0], v: [0, TC, -TS] };
const kw = (x, y, z) => [x, KB_FRONT + (y - KB_FRONT) * TC + z * TS, KB_OZ - (y - KB_FRONT) * TS + z * TC];
const KB_TOP_BACK_Z = kw(0, KB.y, KB_TOP)[2];
const PORT_PLAN = { x: PORT.x - PORT.w / 2, y: KB.y - 1.6, w: PORT.w, d: 1.8, r: 0.8 };
const PORT_Z = PORT.z + PORT.h / 2;

// The picture is cropped to the keyboard alone: the case from the desk to the
// top of the tallest caps at the raised rear edge. SCALE is the scale the
// keyboard was first drawn and audited at, kept so the painter's order the
// audit settled still holds; the page shows the drawing at whatever size fits.
const VIEW = { azimuth: 65, elevation: 22 };
const SCALE = 1.0114268705873097;
const MARGIN = 10;
const FIT = [...k.boxCorners(KB, 0, 0), ...k.corners(KB, 0).map(([x, y]) => kw(x, y, CAP_BASE + ROW_H[0]))];
const SPAN = (() => {
  const flat = FIT.map((point) => k.iso(point, { origin: [0, 0], scale: SCALE, ...VIEW }));
  const edge = (i, pick) => pick(...flat.map((p) => p[i]));
  return { left: edge(0, Math.min), right: edge(0, Math.max), up: edge(1, Math.min), down: edge(1, Math.max) };
})();
const WIDTH = Math.ceil(SPAN.right - SPAN.left + 2 * MARGIN);
const HEIGHT = Math.ceil(SPAN.down - SPAN.up + 2 * MARGIN + 6); // a little room below for the soft shadow
const P = { origin: [MARGIN - SPAN.left, MARGIN - SPAN.up], scale: SCALE, ...VIEW };

const at = (point) => k.iso(point, P);
const S = (paths, style) => k.solidSvg(paths, style);
const L = (d, style) => k.lineSvg(d, style);
const D = (points, style) => k.dotsSvg(points, style);
let solids = 0;
const counted = (svg) => { solids++; return svg; };

// ---- Merisi mark ----
const markSvg = (cls, label = "") =>
  `<svg class="${cls}" viewBox="${mark.view.join(" ")}" ${label ? `role="img" aria-label="${label}"` : 'aria-hidden="true"'}>${mark.inner}</svg>`;

// ---- Scene items ----
// Every drawn part is one item with its true recorded shape, so the Anatomy
// audit can settle the painter's order and check contacts.
// `shapes` is a factory: each audit recorder gets fresh shape objects.
const item = (list, name, at, svg, shapes = () => [], extra = {}) => list.push({ name, at, svg, shapes, ...extra });
const slabShape = (name, plan, z, h, meta = {}, steps = 8) => () => [A.slab(plan, z, h, { name, ...meta }, steps)];

// ---- Keyboard ----
// Physical parts drawn for each board.
const PARTS = { wk: 0, hhkb: 0 };
const DOWN = k.axisVector(P, KF.a.map((n) => -n * PRESS));

// Helpers for parts in the tilted keyboard frame.
const tPoly = (plan, steps) => k.roundedPlan(plan, steps).map(([x, y]) => [x, y - KB_FRONT]);
const tSolid = (plan, z0, h, steps = 3) => G.prismOf(KF, tPoly(plan, steps), z0, z0 + h, P);
const tShape = (name, plan, z0, h, meta = {}, steps = 3) => () => [A.prism(KF, tPoly(plan, steps), z0, z0 + h, { name, ...meta })];
const tOutline = (plan, z, steps = 3) => k.pathOf(k.roundedPlan(plan, steps).map(([x, y]) => at(kw(x, y, z))), true);
const tMatrix = (x, y, z) => {
  const o = at(kw(x, y, z));
  const ex = at(kw(x + 1, y, z));
  const ey = at(kw(x, y + 1, z));
  const f = (n) => Math.round(n * 1000) / 1000;
  return `matrix(${f(ex[0] - o[0])} ${f(ex[1] - o[1])} ${f(ey[0] - o[0])} ${f(ey[1] - o[1])} ${f(o[0])} ${f(o[1])})`;
};
const LOWER = k.insetPlan(KB, SHELF_INSET);
// Chamfered rim profiles (convex), in frames built from the keyboard axes.
const RIMS = (() => {
  const c = CHAMFER, T = TRAY_TOP, H = KB_TOP;
  const along = { o: KF.o, a: KF.u, u: KF.v, v: KF.a };   // profile (y', z), extruded along x
  const across = { o: KF.o, a: KF.v, u: KF.a, v: KF.u };  // profile (z, x), extruded along the keybed
  const yb = KB.y - KB_FRONT, yf = 0;
  const band = (y0, y1) => [[y0, T], [y1, T], [y1, H - c], [y1 - c, H], [y0 + c, H], [y0, H - c]];
  const side = (x0, x1) => [[T, x0], [T, x1], [H - c, x1], [H, x1 - c], [H, x0 + c], [H - c, x0]];
  const mid = (y) => (y - KB_FRONT);
  return [
    { side: "back", F: along, poly: band(yb, yb + RIM.back), s0: KB.x, s1: KB.x + KB.w, at: kw(0, KB.y + RIM.back / 2, T) },
    { side: "front", F: along, poly: band(yf - RIM.front, yf), s0: KB.x, s1: KB.x + KB.w, at: kw(0, KB_FRONT - RIM.front / 2, T) },
    { side: "left", F: across, poly: side(KB.x, KB.x + RIM.side), s0: mid(KB.y + RIM.back), s1: mid(KB_FRONT - RIM.front), at: kw(KB.x + RIM.side / 2, KB.y + KB.d / 2, T) },
    { side: "right", F: across, poly: side(KB.x + KB.w - RIM.side, KB.x + KB.w), s0: mid(KB.y + RIM.back), s1: mid(KB_FRONT - RIM.front), at: kw(KB.x + KB.w - RIM.side / 2, KB.y + KB.d / 2, T) },
  ];
})();
// The rim ends have square outer corners. Carry that same footprint down
// through the tray so no tiny corner ledge reads as an extra part seam.
const CASE_TRAY = { ...KB, r: 0 };

// The tray/rims are one machined case, decomposed only for exact volume audit
// and painter order. Build their exposed boundary instead of stroking each
// prism's hull. Internal contact faces disappear; coplanar face joins dissolve.
// Every retained face is clipped from the same convex prisms the audit sees.
function caseBoundary(parts) {
  const EPS = 1e-7;
  const area = (poly) => G.len3(poly.reduce((sum, p, i) => G.add3(sum, G.cross3(p, poly[(i + 1) % poly.length])), [0, 0, 0])) / 2;
  const clean = (poly) => poly.filter((p, i) => G.len3(G.sub3(p, poly[(i + poly.length - 1) % poly.length])) > EPS);
  const facesOf = ({ F, poly, s0, s1 }) => {
    const ring = poly.reduce((sum, p, i) => { const q = poly[(i + 1) % poly.length]; return sum + p[0] * q[1] - q[0] * p[1]; }, 0) < 0 ? [...poly].reverse() : poly;
    const point = ([x, y], z) => G.add3(F.o, G.add3(G.mul3(F.u, x), G.add3(G.mul3(F.v, y), G.mul3(F.a, z))));
    const low = ring.map((p) => point(p, s0)), high = ring.map((p) => point(p, s1));
    return [[...low].reverse(), high, ...ring.map((_, i) => [low[i], low[(i + 1) % ring.length], high[(i + 1) % ring.length], high[i]])].map((points, index) => {
      const normal = G.unit3(G.cross3(G.sub3(points[1], points[0]), G.sub3(points[2], points[0])));
      return { points, normal, offset: G.dot3(normal, points[0]), endCap: index < 2 };
    });
  };
  const clip = (poly, normal, offset, inside) => {
    const result = [];
    for (let i = 0; i < poly.length; i++) {
      const a = poly[i], b = poly[(i + 1) % poly.length];
      const da = G.dot3(normal, a) - offset, db = G.dot3(normal, b) - offset;
      const keepA = inside ? da <= EPS : da >= EPS;
      const keepB = inside ? db <= EPS : db >= EPS;
      if (keepA) result.push(a);
      if (keepA !== keepB && Math.abs(da - db) > EPS) result.push(G.lerp3(a, b, da / (da - db)));
    }
    const resultClean = clean(result);
    return resultClean.length >= 3 && area(resultClean) > EPS ? resultClean : [];
  };
  const components = parts.map((part) => ({ ...part, faces: facesOf(part.shape) }));
  const boundary = [];
  for (const component of components) for (const face of component.faces) {
    let pieces = [face.points];
    for (const other of components) {
      if (other === component) continue;
      const outside = [];
      for (const piece of pieces) {
        let remainder = piece;
        for (const plane of other.faces) {
          const fragment = clip(remainder, plane.normal, plane.offset, false);
          if (fragment.length) outside.push(fragment);
          remainder = clip(remainder, plane.normal, plane.offset, true);
          if (!remainder.length) break;
        }
        // The remainder is inside the neighboring prism: an internal face.
      }
      pieces = outside;
    }
    for (const points of pieces) boundary.push({ ...face, points, part: component.name, visible: G.dot3(face.normal, G.viewOf(P)) > EPS });
  }
  // Split shared edges at every boundary vertex, including T junctions where
  // an audit decomposition ends in the middle of a continuous outer wall.
  const vertices = boundary.flatMap((face) => face.points);
  const outerContour = G.hullOf(vertices.map(at));
  const onOuterContour = (point) => outerContour.some((a, i) => {
    const b = outerContour[(i + 1) % outerContour.length], dx = b[0] - a[0], dy = b[1] - a[1];
    const t = Math.max(0, Math.min(1, ((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / (dx * dx + dy * dy)));
    return Math.hypot(point[0] - a[0] - t * dx, point[1] - a[1] - t * dy) < EPS;
  });
  const keyOf = (p) => p.map((n) => n.toFixed(6)).join(",");
  const edges = new Map();
  for (const face of boundary) for (let i = 0; i < face.points.length; i++) {
    const a = face.points[i], b = face.points[(i + 1) % face.points.length], ab = G.sub3(b, a), length2 = G.dot3(ab, ab);
    const stops = [0, 1];
    for (const p of vertices) {
      const t = G.dot3(G.sub3(p, a), ab) / length2;
      if (t > EPS && t < 1 - EPS && G.len3(G.sub3(p, G.lerp3(a, b, t))) < EPS) stops.push(t);
    }
    const sorted = [...new Set(stops.map((t) => +t.toFixed(10)))].sort((x, y) => x - y);
    for (let j = 1; j < sorted.length; j++) {
      const from = G.lerp3(a, b, sorted[j - 1]), to = G.lerp3(a, b, sorted[j]);
      if (G.len3(G.sub3(to, from)) <= EPS) continue;
      const key = [keyOf(from), keyOf(to)].sort().join("|");
      const edge = edges.get(key) || { from, to, faces: [] };
      edge.faces.push(face); edges.set(key, edge);
    }
  }
  const paths = new Map(parts.map(({ name }) => [name, { fill: "", outline: "", crease: "", top: "", shades: ["", "", "", ""] }]));
  for (const face of boundary.filter((face) => face.visible)) {
    const d = k.pathOf(face.points.map(at), true), pathsOfPart = paths.get(face.part);
    pathsOfPart.fill += d;
    const band = G.toneOf(face.normal, P);
    if (band === 4) pathsOfPart.top += d; else pathsOfPart.shades[band] += d;
  }
  let dissolved = 0, softened = 0;
  for (const edge of edges.values()) {
    if (edge.faces.length < 2) throw new Error(`open upper-case boundary at ${keyOf(edge.from)} → ${keyOf(edge.to)}`);
    const shown = edge.faces.filter((face) => face.visible);
    if (!shown.length) continue;
    const sharp = edge.faces.some((a) => edge.faces.some((b) => G.dot3(a.normal, b.normal) < Math.cos(0.35)));
    if (!sharp && shown.length === edge.faces.length) { dissolved++; continue; }
    const silhouette = shown.length < edge.faces.length;
    const localHeight = (point) => G.dot3(G.sub3(point, KF.o), KF.a);
    const atTop = Math.min(localHeight(edge.from), localHeight(edge.to)) >= KB_TOP - CHAMFER - EPS;
    // A one-piece rim has continuous chamfer contours, not strokes across
    // each extrusion's end. Keep the actual silhouette and lateral profile
    // contours; let shading describe the short top-corner transitions.
    const endJoin = edge.faces.some((face) => face.endCap && face.part.startsWith("rim."));
    const upperJoin = new Set(edge.faces.map((face) => face.part)).size > 1 && edge.faces.every((face) => G.dot3(face.normal, KF.a) > EPS);
    // A decomposition-face silhouette can still cross the top of the
    // overall shell. Only its real outer contour gets an outline here.
    const outerEdge = onOuterContour(at(G.lerp3(edge.from, edge.to, 0.5)));
    const middle = G.sub3(G.lerp3(edge.from, edge.to, 0.5), KF.o);
    const x = G.dot3(middle, KF.u), y = G.dot3(middle, KF.v) + KB_FRONT;
    const corner = (x <= KEYS_X + CHAMFER || x >= KEYS_X + 15 * U - CHAMFER) && (y <= KEYS_Y + CHAMFER || y >= KEYS_Y + 5 * U - CHAMFER);
    const shortCorner = corner && G.len3(G.sub3(edge.to, edge.from)) <= Math.max(RIM.side, RIM.front) + 2 * CHAMFER;
    if (atTop && (endJoin || upperJoin || shortCorner) && (!silhouette || !outerEdge)) { softened++; continue; }
    const d = k.pathOf([at(edge.from), at(edge.to)]), pathsOfPart = paths.get(shown[0].part);
    if (shown.length < edge.faces.length) pathsOfPart.outline += d;
    else pathsOfPart.crease += d;
  }
  return { paths, faces: boundary.length, dissolved, softened };
}
// HHKB blockers are integral material, not inserts. Their footprints meet
// the adjacent side/front rims through the inner chamfers, closing the old
// decorative gaps. The same prisms join the boundary union and the audit.
const CASE_BLOCKERS = Object.fromEntries(["wk", "hhkb"].map((id) => [id, blockersOf(id).map((b, index) => {
  const left = b.x === 0;
  return { name: `blocker${index}`, plan: { x: KEYS_X + b.x * U - (left ? CHAMFER : 0), y: KEYS_Y + b.row * U, w: b.w * U + CHAMFER, d: U + CHAMFER, r: 0 } };
})]));
const CASE_BOUNDARY = Object.fromEntries(["wk", "hhkb"].map((id) => [id, caseBoundary([
  { name: "tray", shape: A.prism(KF, tPoly(CASE_TRAY, 6), 0, TRAY_TOP) },
  ...RIMS.map((rim) => ({ name: `rim.${rim.side}`, shape: A.prism(rim.F, rim.poly, rim.s0, rim.s1) })),
  ...CASE_BLOCKERS[id].map(({ name, plan }) => ({ name, shape: A.prism(KF, tPoly(plan, 3), TRAY_TOP, KB_TOP) })),
]) ]));

const KB_FEET = k.corners(LOWER, 9);
// Lower case: a wedge whose top is the upper case's underside plane.
const LOWER_FRAME = { o: [0, 0, 0], a: [1, 0, 0], u: [0, 1, 0], v: [0, 0, 1] };
const LOWER_POLY = (() => {
  const front = kw(0, LOWER.y + LOWER.d, 0);
  const back = kw(0, LOWER.y, 0);
  return [[front[1], KB_Z], [back[1], KB_Z], [back[1], back[2]], [front[1], front[2]]];
})();

// Items for one board. Full travel translates each rigid cap, including its
// bottom face, along the same local normal used by the live SVG transform.
function board(id, pressed = false) {
  const list = [];
  let parts = 0;
  const caseMeta = { owner: `${id}.case` };
  KB_FEET.forEach(([x, y], index) => {
    const plan = { x: x - 4, y: y - 4, w: 8, d: 8, r: 1 };
    parts++;
    item(list, `${id}.foot${index}`, [x, y, 0], counted(S(k.slabOf(plan, 0, KB_Z, P, 2), { tone: "lo", className: "kx-case" })), slabShape(`${id}.foot${index}`, plan, 0, KB_Z, { ...caseMeta, ground: true }, 2)); // the feet stand on the desk
  });
  parts++; // lower case
  item(list, `${id}.lower`, [0, LOWER.y + LOWER.d / 2, KB_Z], `<path class="iso-halo" d="${k.haloOf(KB, 0, 5, P)}"/>` + counted(S(G.prismOf(LOWER_FRAME, LOWER_POLY, LOWER.x, LOWER.x + LOWER.w, P), { tone: "lo", crease: "faint", className: "kx-case kx-lower" })), () => [A.prism(LOWER_FRAME, LOWER_POLY, LOWER.x, LOWER.x + LOWER.w, { name: `${id}.lower`, ...caseMeta })]);
  parts++; // upper case: tray + four rims
  item(list, `${id}.tray`, kw(0, KB.y + KB.d / 2, 0), counted(S(CASE_BOUNDARY[id].paths.get("tray"), { tone: "mid", crease: "faint", className: "kx-case" })), tShape(`${id}.tray`, CASE_TRAY, 0, TRAY_TOP, caseMeta, 6));
  // Rims: chamfered cross-sections extruded along the rim, in the keyboard
  // frame. Front/back run along x; the sides run along the keybed between them.
  for (const rim of RIMS) item(list, `${id}.rim.${rim.side}`, rim.at, counted(S(CASE_BOUNDARY[id].paths.get(`rim.${rim.side}`), { tone: "mid", crease: "faint", className: "kx-case" })), () => [A.prism(rim.F, rim.poly, rim.s0, rim.s1, { name: `${id}.rim.${rim.side}`, ...caseMeta })]);
  parts++; // rear-center USB-C port boss, proud of the back rim
  item(list, `${id}.port`, kw(PORT.x, PORT_PLAN.y + PORT_PLAN.d / 2, PORT_Z), counted(S(tSolid(PORT_PLAN, PORT.z, PORT.h, 2), { tone: "lo", className: "kx-case" })), tShape(`${id}.port`, PORT_PLAN, PORT.z, PORT.h, caseMeta, 2));
  for (const cap of capsOf(id)) {
    const plan = { x: KEYS_X + cap.x * U + 0.8, y: KEYS_Y + cap.row * U + 0.8, w: cap.w * U - 1.6, d: U - 1.6, r: 1.9 };
    // The exposed switch stem retracts into the real recessed floor. Its
    // moving top supports the cap in every pose; it is a separate part, not
    // a shortened cap or an audit-only contact. Runtime interpolates these
    // same projected prism vertices, with the base fixed at the floor.
    const stem = { x: plan.x + plan.w / 2 - 2, y: plan.y + plan.d / 2 - 2, w: 4, d: 4, r: 0 };
    const stemSvg = (down) => S(tSolid(stem, TRAY_TOP, CAP_BASE - down - TRAY_TOP, 1), { tone: "lo", crease: "none" });
    const restPaths = [...stemSvg(0).matchAll(/d="([^"]*)"/g)].map((m) => m[1]);
    const fullPaths = [...stemSvg(PRESS).matchAll(/d="([^"]*)"/g)].map((m) => m[1]);
    const numbers = (d) => d.match(/-?\d*\.?\d+/g).map(Number);
    restPaths.forEach((d, i) => {
      if (d.replace(/-?\d*\.?\d+/g, "#") !== fullPaths[i].replace(/-?\d*\.?\d+/g, "#")) throw new Error("switch stem path topology changed");
    });
    let pathIndex = 0;
    const stemMarkup = stemSvg(pressed ? PRESS : 0).replace(/d="([^"]*)"/g, (match) => {
      const i = pathIndex++;
      return `${match} data-rest="${restPaths[i]}" data-full="${numbers(fullPaths[i]).join(",")}"`;
    });
    parts++;
    item(list, `${id}.switch.${cap.code}`, kw(stem.x + 2, stem.y + 2, TRAY_TOP), `<g class="kx-switch" data-switch="${cap.code}">${counted(stemMarkup)}</g>`, tShape(`${id}.switch.${cap.code}`, stem, TRAY_TOP, CAP_BASE - (pressed ? PRESS : 0) - TRAY_TOP, {}, 1));
    const h = ROW_H[cap.row];
    const top = CAP_BASE + h;
    const wide = cap.w >= 1.5 || cap.legend.length > 2;
    const size = wide ? (cap.legend.length > 6 ? 3.6 : 4.2) : 5.8;
    const tx = wide ? plan.x + 2.6 : plan.x + plan.w / 2 - size * 0.3;
    const ty = wide ? plan.y + plan.d - 3.6 : plan.y + plan.d / 2 + size * 0.36;
    const ink = id === "hhkb" ? HHKB_LEGEND[cap.code] || "" : "";
    const legend = cap.legend ? `<text class="kx-legend"${ink ? ` data-ink="${ink}"` : ""} transform="${tMatrix(tx, ty, top)}" font-size="${size}">${cap.legend.replace(/&/g, "&amp;").replace(/</g, "&lt;")}</text>` : "";
    parts++;
    item(list, `${id}.key.${cap.code}`, kw(plan.x + plan.w / 2, plan.y + plan.d / 2, CAP_BASE), `<g class="kx-key" data-key="${cap.code}" data-role="${cap.role}"${pressed ? ` transform="translate(${DOWN.join(" ")})"` : ""}>${counted(S(tSolid(plan, CAP_BASE, h), { tone: "mid", crease: "faint" }))}${L(tOutline(k.insetPlan(plan, 1.8), top), { tone: "faint" })}${legend}</g>`, tShape(`${id}.key.${cap.code}`, plan, CAP_BASE - (pressed ? PRESS : 0), h));
  }
  CASE_BLOCKERS[id].forEach(({ name, plan }) => {
    item(list, `${id}.${name}`, kw(plan.x + plan.w / 2, plan.y + plan.d / 2, TRAY_TOP), counted(S(CASE_BOUNDARY[id].paths.get(name), { tone: "mid", crease: "faint", className: "kx-case kx-blocker" })), tShape(`${id}.${name}`, plan, TRAY_TOP, KB_TOP - TRAY_TOP, { ...caseMeta,
      // Exact disjoint audit partition of the same case union: shared
      // material belongs to the rims, not to two overlapping records.
      cut: RIMS.map((rim) => A.prism(rim.F, rim.poly, rim.s0, rim.s1)),
    }));
  });
  PARTS[id] = parts;
  return list;
}

// Internal geometry contract probe: uses the actual board factories without
// generating a page or running the cable audit. Kept for the regression test.
if (argv.includes("--key-motion-json")) {
  const boards = Object.fromEntries(["wk", "hhkb"].map((id) => [id, [false, true].map((pressed) => board(id, pressed).filter((it) => it.name.includes(".key.") || it.name.includes(".switch.")).map((it) => ({ name: it.name, shapes: it.shapes(), svg: it.svg })))]));
  writeFileSync(1, JSON.stringify({ boards, normal: KF.a, travel: PRESS, down: k.axisVector(P, KF.a.map((n) => -n * PRESS)) }));
  process.exit(0);
}

// ---- Assembly ----
// Each board is one scene, settled into a painter's order of its own. The
// page draws both, and the theme shows one.
function scene(id, pressed = false) {
  const R = A.recorder(P);
  const items = board(id, pressed).map((spec) => {
    const shapes = spec.shapes();
    shapes.forEach(R.solid);
    return R.put({ at: spec.at, name: spec.name, piece: "scene", svg: spec.svg, shapes });
  });
  return { R, items };
}

const sortByKey = (items) => items.slice().sort((a, b) => a.key - b.key);
const settled = {};
for (const id of ["wk", "hhkb"]) {
  const { R, items } = scene(id);
  A.settle(R, P);
  settled[id] = { R, items: sortByKey(items) };
}
const boardOrder = (id) => settled[id].items.map((it) => it.name);
const svgOf = new Map([...board("wk"), ...board("hhkb")].map((spec) => [spec.name, spec.svg]));
const sceneSvg = ["wk", "hhkb"].map((id) => `<g class="kx-board" data-board="${id}">${boardOrder(id).map((name) => svgOf.get(name)).join("")}</g>`).join("");

if (argv.includes("--audit")) {
  for (const [id, boundary] of Object.entries(CASE_BOUNDARY)) console.log(`Upper-case ${id} union boundary: ${boundary.faces} external face fragments; ${boundary.dissolved} coplanar edges dissolved; ${boundary.softened} top-corner transitions un-stroked.`);
  let total = 0;
  for (const id of ["wk", "hhkb"]) {
    for (const pressed of [false, true]) {
      const { R, items } = scene(id, pressed);
      A.settle(R, P);
      const rank = new Map(boardOrder(id).map((name, index) => [name, index]));
      for (const it of items) it.key = rank.get(it.name);
      const started = Date.now();
      const result = A.audit(R, P);
      const count = A.failures(result);
      total += count;
      console.log(`\n=== audit ${id} ${pressed ? "keys at full travel" : "rest"} · ${R.solids.length} solids · ${R.items.length} items · ${((Date.now() - started) / 1000).toFixed(1)} s`);
      console.log(A.report(result));
      console.log(count ? `audit failed: ${count} problem${count === 1 ? "" : "s"}` : "audit passed");
    }
  }
  if (total) process.exitCode = 1;
}

const keyboardSvg = k.figureSvg({
  width: WIDTH,
  height: HEIGHT,
  label: "A drawing of a compact keyboard. The next key is yellow. Each key moves down when you press it.",
  body: [sceneSvg],
});

// ---- Page ----
const css = `<style>${interlockCss}
.kx-section{margin-top:44px}
.kx-section h2{margin:0 0 10px;color:var(--anatomy-strong);font-size:20px;letter-spacing:-.005em}
.kx-table{overflow-x:auto}
.kx-table table{border-collapse:collapse;width:100%;font-size:14px;color:var(--anatomy-text)}
.kx-table th,.kx-table td{padding:8px 12px 8px 0;border-bottom:1px solid var(--anatomy-lo);text-align:left;vertical-align:top}
.kx-table thead th{font:600 12px/1.3 var(--anatomy-mono);color:var(--anatomy-text)}
.kx-table tbody th{color:var(--anatomy-strong);font-weight:600}
.kx-table tbody th,.kx-table td:nth-child(2){white-space:normal;overflow-wrap:anywhere}
.kx-section h3{margin:18px 0 8px;color:var(--anatomy-strong);font-size:15px;font-weight:650}
.kx-section kbd,.kx-keys kbd{font:12px/1.4 var(--anatomy-mono);color:var(--anatomy-strong);border:1px solid var(--anatomy-mid);border-radius:4px;padding:1px 6px}
.kx-small{margin:10px 0 0;color:var(--anatomy-text);font-size:14px}
/* Words that change share their cell with a hidden copy of the longest ones, so the page never moves. */
.kx-words{display:grid;min-width:0}
.kx-words>*,.kx-words::after{grid-area:1 / 1;min-width:0}
.kx-words::after{content:attr(data-longest);visibility:hidden}
.kx-keys{display:grid;grid-template-columns:repeat(2,1fr);gap:8px 22px;margin:0}
* + .kx-keys{margin-top:10px}
.kx-keys div{display:flex;gap:12px;align-items:baseline;justify-content:flex-start;border-bottom:1px solid var(--anatomy-lo);padding-bottom:6px}
.kx-keys dt{white-space:nowrap;flex:0 0 auto;min-width:5.6em}
.kx-keys dd{margin:0;color:var(--anatomy-text);font-size:14px;text-align:left;flex:1 1 auto}
.kx-points{margin:14px 0 0;padding-left:20px;color:var(--anatomy-text);font-size:15px;display:grid;gap:8px}
.kx-points b{color:var(--anatomy-strong)}
.kx-points li:focus{outline:2px solid var(--anatomy-strong);outline-offset:4px}
.kx-setup{margin:0;padding-left:1.3em;display:grid;gap:8px;font-size:16px;color:var(--anatomy-text)}
.kx-fold{margin-top:14px}
.kx-fold summary{cursor:pointer;color:var(--anatomy-text);padding:6px 0}
.kx-fold summary:focus-visible{outline:2px solid var(--anatomy-strong);outline-offset:3px}
.kx-fold .iso-page,.kx-fold figure{margin-top:8px}
.iso-plate-corner,.iso-legend{color:var(--anatomy-text)}
[data-readout]{visibility:hidden}
#kx-setup:focus{outline:none}
.kx-head{display:flex;flex-wrap:wrap;align-items:center;gap:12px;margin:0}
.kx-head h1{margin:0;color:var(--anatomy-strong);font-size:24px;line-height:1.1;letter-spacing:-.01em;font-weight:650}
.kx-logo{width:20px;height:auto;color:var(--anatomy-strong);flex:none}
.kx-tagline{margin:0;color:var(--anatomy-text);font-size:15px}
.kx-head .kx-theme{margin-left:auto;min-height:30px;padding:3px 10px;font-size:12px;color:var(--anatomy-text);border-color:var(--anatomy-lo)}
button{font:inherit;color:var(--anatomy-strong);background:var(--anatomy-card);border:1px solid var(--anatomy-mid);border-radius:6px;padding:7px 12px;cursor:pointer;min-height:36px}
button:hover{border-color:var(--anatomy-hi)}
button:disabled{opacity:.45;cursor:not-allowed}
button:focus-visible,a:focus-visible{outline:2px solid var(--anatomy-strong);outline-offset:3px}
.iso-stage{touch-action:manipulation;border-radius:4px}
/* Both drawings that take keys show where focus is, every time. The practice
   keyboard shows it even after a click, because typing goes there. */
.iso-stage:focus{outline:none}
.iso-stage:focus-visible,[data-kb-stage]:focus{outline:3px solid var(--anatomy-strong);outline-offset:3px}
/* The body holds the page's margins, so its height is the whole page and the
   parent frame never cuts off the last line. */
body.iso{display:flow-root}
/* the keyboard drawing */
.kx-key{cursor:pointer}
.kx-legend{fill:var(--kx-ink);font-family:ui-sans-serif,system-ui,-apple-system,sans-serif;font-weight:600}
.kx-legend[data-ink="pink"]{fill:#ff86b6}.kx-legend[data-ink="cyan"]{fill:#86e3f2}.kx-legend[data-ink="lilac"]{fill:#bfaef2}
.kx-key[data-down] .iso-edge{stroke:var(--anatomy-lit);stroke-width:1px}
/* Boards follow the theme: light shows the silver WK, dark the black HHKB. */
body[data-theme="light"] [data-board="hhkb"],body:not([data-theme="light"]) [data-board="wk"]{display:none}
/* Cap and case palettes from the reference photos, four-tone shading kept. */
[data-board="wk"] .kx-case{--anatomy-face:#dfe2e6;--anatomy-paper:#dfe2e6;--anatomy-top:#eceef1;--anatomy-shade-3:#d6dade;--anatomy-shade-2:#ccd1d7;--anatomy-shade-1:#c0c6cd;--anatomy-shade-0:#b3b9c1;--anatomy-mid:#8d939b;--anatomy-faint:#c3c8ce}
[data-board="wk"] [data-role="alpha"]{--anatomy-face:#ebe3cf;--anatomy-paper:#ebe3cf;--anatomy-top:#f3ecdb;--anatomy-shade-3:#e3dac3;--anatomy-shade-2:#d9cfb6;--anatomy-shade-1:#cec3a9;--anatomy-shade-0:#c2b69b;--anatomy-mid:#8f8571;--anatomy-faint:#d4cab2;--kx-ink:#3a3832;--anatomy-lit-top:#fff8e6;--anatomy-lit-shade:#e9dfc6}
[data-board="wk"] [data-role="mod"]{--anatomy-face:#b3d0bc;--anatomy-paper:#b3d0bc;--anatomy-top:#c0dbc8;--anatomy-shade-3:#a8c7b2;--anatomy-shade-2:#9dbda8;--anatomy-shade-1:#91b29d;--anatomy-shade-0:#85a691;--anatomy-mid:#5f7f69;--anatomy-faint:#a2c1ac;--kx-ink:#2c4234;--anatomy-lit-top:#d3ecda;--anatomy-lit-shade:#a6c9b1}
[data-board="wk"] [data-role="accent"]{--anatomy-face:#aebdce;--anatomy-paper:#aebdce;--anatomy-top:#bccadb;--anatomy-shade-3:#a4b4c6;--anatomy-shade-2:#99a9bc;--anatomy-shade-1:#8e9eb2;--anatomy-shade-0:#8292a6;--anatomy-mid:#5d6d82;--anatomy-faint:#a1b0c2;--kx-ink:#232e3b;--anatomy-lit-top:#d0dcea;--anatomy-lit-shade:#a5b5c8}
[data-board="hhkb"] .kx-case{--anatomy-face:#1a1b1e;--anatomy-paper:#1a1b1e;--anatomy-top:#222327;--anatomy-shade-3:#18191c;--anatomy-shade-2:#151619;--anatomy-shade-1:#121315;--anatomy-shade-0:#0e0f11;--anatomy-mid:#4a4c52;--anatomy-faint:#2a2b2f}
[data-board="hhkb"] [data-role="alpha"]{--anatomy-face:#41444c;--anatomy-paper:#41444c;--anatomy-top:#4b4e57;--anatomy-shade-3:#3b3e46;--anatomy-shade-2:#35383f;--anatomy-shade-1:#2f3238;--anatomy-shade-0:#292b31;--anatomy-mid:#70747f;--anatomy-faint:#55585f;--kx-ink:#eceef2;--anatomy-lit-top:#5d616b;--anatomy-lit-shade:#454850}
[data-board="hhkb"] [data-role="mod"]{--anatomy-face:#26282c;--anatomy-paper:#26282c;--anatomy-top:#2e3035;--anatomy-shade-3:#222428;--anatomy-shade-2:#1e2024;--anatomy-shade-1:#1b1c20;--anatomy-shade-0:#17181b;--anatomy-mid:#555861;--anatomy-faint:#3a3c42;--kx-ink:#d4d6dc;--anatomy-lit-top:#3c3f46;--anatomy-lit-shade:#2c2e33}
/* The next key has to be found at a glance, on both boards. */
[data-board] .kx-key .iso-solid[data-lit]{--anatomy-lit-top:#ffd84d;--anatomy-lit-shade:#e2b62f}
.kx-key:has([data-lit]) .kx-legend{fill:#1b1a14}
.iso-page{width:min(760px,100% - 32px);margin:40px auto 72px}
/* At every width the checks plate drops its figure number and repeated title
   (the disclosure already names it) and prints the shortcut hint as ordinary,
   wrapping text, so the hint never runs past the plate. */
.kx-fold .iso-plate{padding:14px 12px 18px}
.kx-fold .iso-plate-corners{position:static;inset:auto;margin:0 0 8px}
.kx-fold .iso-plate-corner[data-corner="fig"],.kx-fold .iso-plate-corner[data-corner="title"],.kx-fold .iso-plate-corner[data-corner="readout"]{display:none}
.kx-fold .iso-plate-corner[data-corner="hint"]{position:static;display:block;white-space:normal;line-height:1.45;letter-spacing:.04em}
@media (max-width:560px){.kx-keys{grid-template-columns:1fr}
  .kx-table thead{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
  .kx-table table,.kx-table tbody,.kx-table tr,.kx-table th,.kx-table td{display:block}
  .kx-table tr{display:grid;grid-template-columns:1fr auto;gap:2px 10px;padding:9px 0;border-bottom:1px solid var(--anatomy-lo)}
  .kx-table th,.kx-table td{border:0;padding:0}
  .kx-table td:last-child{grid-column:1 / -1}}
@media (max-width:899px){
  .iso-page{width:calc(100% - 20px);margin-top:12px;margin-bottom:24px}
  .kx-tagline{order:3;width:100%;font-size:14px}
}
@media (min-width:900px){
  .iso-page{width:min(1320px,calc(100% - 40px));max-width:none;margin-top:18px}
  .kx-section{max-width:760px}
}
${screensCss}</style>`;

const lockPlate = k.plateHtml({
  fig: "Fig 1",
  title: "Checks before a click on a control",
  hint: "Choose a gate to change it, and the Space key to test. With the drawing focused, the keys 1, 2, 3 and Space do the same.",
  readout: "gate 1 shut · clicks 0",
  keys: [
    { mark: "lit", label: "The pins move down when you press a key" },
    { mark: "raised", label: "A shut gate stops the chain" },
  ],
  caption: "This model shows three of Arpino’s checks. With all three gates open, one press of the Space key is one simulated click.",
  body: `<div class="iso-stage" tabindex="0" role="group" aria-label="Checks model. With this drawing focused, press 1, 2 or 3 to change a gate. Tap Space to test.">${interlockSvg()}</div>`,
});

const kbd = (text) => `<kbd>${text}</kbd>`;
const sections = `<section class="kx-section" aria-labelledby="kx-choice">
  <h2 id="kx-choice">Which mode fits the job?</h2>
  <ul class="kx-points">
    <li><b>Grid</b> works by location. Tap Right Command to aim at a spot, even on a drawing or a map.</li>
    <li><b>Quick Mode</b> works by label. Tap Right Option, and the controls in the front window get short labels.</li>
    <li><b>Free Mode</b> lets you steer. Press M in Grid or in Quick Mode, then move the pointer with W, A, S and D.</li>
  </ul>
  <details class="kx-fold">
    <summary>How does Fine aim pick one button out of four?</summary>
    <p>In the poster, A picks the top row. Y picks the last column. That square contains four buttons.</p>
    <p>In the Mac app, Tab and Shift-Tab go from one button to the next. The green outline shows which one Space clicks.</p>
    <p>The small grid stays faintly visible behind the outline. The third letter picks a spot inside the square. J means row two, column three of the small 4 × 4 grid. That puts it over the upper-right button in this example.</p>
    <p>You can type J at once, before you see an outline. Space clicks what the overlay marks when you press it: the outlined button, or your exact spot.</p>
  </details>
  <details class="kx-fold">
    <summary>How do I find a control in a busy window?</summary>
    <p>A label has one or two letters, and no label is the start of another. So a label counts as soon as you’ve typed it.</p>
    <ul class="kx-points">
      <li><b>Know the name?</b> Press ${kbd("/")} and type a part of it without spaces: “deleteaccount” finds Delete Account. An exact name comes first: “save” picks Save, even next to Save As…. Press ${kbd("/")} twice, and only the whole name counts. You don’t have to wait for the labels. If nothing matches, press ${kbd("Delete")} to correct it.</li>
      <li><b>Know the area?</b> Press ${kbd("Tab")} before you type a label. It divides the window into 16 areas. Choose one, then type the label on the control.</li>
      <li><b>Not in view yet?</b> Scroll with the arrow keys, a trackpad or a mouse. New labels appear when the page stands still.</li>
      <li><b>In a menu that opens under the pointer?</b> Type the label of its button, press ${kbd("M")}, then tap Right Option. The pointer is on the button now, so the menu opens and gets labels.</li>
    </ul>
    <p class="kx-small">These are Mac app controls. In browser practice, Tab always leaves the keyboard.</p>
  </details>
  <details class="kx-fold">
    <summary>How do I check several boxes or select a range?</summary>
    <p><b>For several checkboxes,</b> open Quick Mode and press ${kbd("B")} before you type a label. Quick Mode then stays open after each click on a checkbox. Press ${kbd("B")} again to stop.</p>
    <p>Type a label, check the highlighted box and press ${kbd("Space")}. All the labels then come back for the next box. A click on anything else closes Quick Mode as usual, and so does ${kbd("Esc")}.</p>
    <p><b>For a range of rows,</b> start with a row selected in the app. In Quick Mode, type the label of the last row. Hold ${kbd("Shift")} and press ${kbd("Space")}. To add single rows, hold ${kbd("Command")} instead. The app decides which rows that selects.</p>
  </details>
  <details class="kx-fold">
    <summary>How do I set a slider or move something exactly?</summary>
    <p>In Quick Mode, a slider has its label on the knob. Type the label, press ${kbd("M")} to go there, then ${kbd("U")} to pick up the knob. If you stop after ${kbd("M")}, look before you press ${kbd("U")}: it picks up what is under the pointer by then.</p>
    <p>Each arrow key now moves it by one point, or by ten with ${kbd("Shift")}. Hold the key to go on. Press ${kbd("U")} again to let go.</p>
    <p>This works for a divider, a picture or a window too. To take a window to another space, pick it up by its title bar, press Control-Right Arrow and drop it there. The grid also works in Mission Control, so you can drop the window on a space at the top.</p>
    <p class="kx-small">Chrome doesn’t say where the knob is. There, the label stands in the middle of the slider, and a click sets it to that place.</p>
  </details>
</section>
<section class="kx-section" aria-labelledby="kx-setup-h" id="kx-setup" tabindex="-1">
  <h2 id="kx-setup-h">Use Arpino on your Mac</h2>
  <p>Arpino 1.0.1 runs on Apple silicon Macs with macOS 27.2 or later. It is free and open source. Download the signed app from <b>github.com/packman86/arpino</b> or install it with Homebrew using <code>brew install --cask packman86/tap/arpino</code>.</p>
  <p>If you paused Arpino for these examples, leave keyboard practice with Tab. Then choose <b>Resume Arpino</b> in its menu.</p>
  <p>The first time that you open Arpino, a small window with three steps appears. Later, you find it in the menu under <b>Getting Started…</b></p>
  <ol class="kx-setup">
    <li><b>Allow Arpino in System Settings.</b> A guide beside the page shows you what to click.</li>
    <li><b>Open the grid.</b> Tap Right Command.</li>
    <li><b>Click a button with your keys.</b> For this, turn on <b>Pointer Actions</b> in the same window. Until then, Arpino only shows its targets.</li>
  </ol>
  <details class="kx-fold"><summary>Why does macOS show red warnings?</summary>
    <p>Arpino has to hear its keys, find controls and move the pointer. macOS has one permission for all of that, and no smaller one is enough.</p>
    <p>In macOS 27.3 or later, its page has the name <b>System &amp; App Protection Override</b>. The red warnings list everything that an app could do with it. In macOS 27.2, the page has the name <b>Device Control and Data Access</b> and a switch for Arpino.</p>
    <p>Arpino has no network code, so nothing leaves your Mac. The code is public, and its threat model says what Arpino reads and what it doesn’t.</p>
    <p>While Arpino listens, macOS 27.3 shows a symbol next to Arpino’s icon in the menu bar.</p>
  </details>
  <p class="kx-small">To tap, press and quickly release the key on its own. Right Command and Right Option work normally when you hold them with another key. You can choose other opening keys in Arpino’s Settings, also F13 to F20.</p>
  <p class="kx-small">On this page, one press shows a whole movement. On your Mac, hold a direction key to move, and release it to stop. Return can stand in for the opening tap only on this page.</p>
  <p class="kx-small">With more than one display, the grid opens on the display with the pointer. Press ${kbd("]")} for the next display or ${kbd("[")} for the previous one.</p>
  <details class="kx-fold"><summary>Less common modes</summary>
    <div class="kx-table"><table>
      <thead><tr><th scope="col">Mode</th><th scope="col">Default</th></tr></thead>
      <tbody>
        <tr><th scope="row">Grid for the front window</th><td>With the display grid open, tap Right Command again</td></tr>
        <tr><th scope="row">Continuous Grid</th><td>With the display grid open, press ${kbd("B")}. Arpino clicks when you release the third letter, and a new grid opens. ${kbd("Tab")} repeats the last click.</td></tr>
        <tr><th scope="row">Pause</th><td>The menu bar icon, or ${kbd("⌃⌥⌘P")}. It works in every mode, also during a drag.</td></tr>
      </tbody>
    </table></div>
  </details>
</section>
<section class="kx-section" aria-labelledby="kx-keys">
  <h2 id="kx-keys">The keys you need</h2>
  <h3 id="kx-keys-grid">In the Grid and Quick Mode</h3>
  <dl class="kx-keys">
    <div><dt>${kbd("Space")}</dt><dd>Click the selected target</dd></div>
    <div><dt>${kbd("Esc")}</dt><dd>Close the overlay. During a drag, let go of the item here.</dd></div>
    <div><dt>${kbd("Delete")}</dt><dd>Step back. After a movement with the arrow keys, Delete takes all of it back.</dd></div>
    <div><dt>${kbd("← ↑ ↓ →")}</dt><dd>In Grid, move the target by one point, or by ten with Shift. Hold the key to go on. In Quick Mode, these keys go to the app, for example to scroll.</dd></div>
    <div><dt>${kbd("U")}</dt><dd>In Grid, pick up the item at the target. Choose the destination and press U again to drop it. In Quick Mode, press M first.</dd></div>
    <div><dt>${kbd("M")}</dt><dd>Go to Free Mode. If you have chosen a target, the pointer goes there first.</dd></div>
    <div><dt>${kbd("[ ]")}</dt><dd>Move the grid to another display</dd></div>
  </dl>
  <p class="kx-small">Hold Shift, Command, Option or Control with Space or another click key, and the click has them too.</p>
  <h3 id="kx-keys-free">In Free Mode</h3>
  <p class="kx-small">Tap Right Command, then press M. To start Free Mode from anywhere, give it a shortcut in <b>Settings → Shortcuts</b>.</p>
  <dl class="kx-keys">
    <div><dt>${kbd("W A S D")}</dt><dd>Hold to move up, left, down or right. Hold two for a diagonal.</dd></div>
    <div><dt>${kbd("← ↑ ↓ →")}</dt><dd>Move by exactly one point, or by ten with Shift</dd></div>
    <div><dt>${kbd("Space")}</dt><dd>Tap to click. Tap twice to double-click. Hold it while you move to drag. Free Mode stays open.</dd></div>
    <div><dt>${kbd("Return")}</dt><dd>Click and leave Free Mode, for example to type in a field</dd></div>
    <div><dt>${kbd("U")}</dt><dd>Pick up the item at the pointer. Press U again to drop it.</dd></div>
    <div><dt>${kbd("Esc")}</dt><dd>Leave Free Mode</dd></div>
  </dl>
  <p class="kx-small">If you press a button key while you scroll, Free Mode closes, because a page that moves under a click is a risk. A note near the pointer says why. While you drag, Arpino ignores the scroll keys.</p>
  <details class="kx-fold"><summary>More keys</summary>
    <h3 id="kx-more-grid">In the Grid and Quick Mode</h3>
    <dl class="kx-keys">
      <div><dt>${kbd("Z")}</dt><dd>Double-click</dd></div>
      <div><dt>${kbd("N")}</dt><dd>Right-click</dd></div>
      <div><dt>${kbd("X")}</dt><dd>Middle-click</dd></div>
      <div><dt>${kbd("Return")}</dt><dd>Do the selected action. At first, that is a click.</dd></div>
      <div><dt>${kbd("Page Down")}</dt><dd>Change the button that Return uses: left, right, middle, Back or Forward</dd></div>
      <div><dt>${kbd("V")}</dt><dd>Change the click count that Return uses: one, two or three</dd></div>
      <div><dt>${kbd("Page Up")}</dt><dd>Change what Return does: click, or move the pointer there without a click</dd></div>
      <div><dt>${kbd("Tab")}</dt><dd>In Grid, go to the next control in the square, and with Shift to the one before. In Quick Mode, choose an area.</dd></div>
      <div><dt>${kbd("C")}</dt><dd>In Grid, find the controls near the middle of your selection</dd></div>
      <div><dt>${kbd("/")}</dt><dd>In Quick Mode, search for a control by its name. Press it twice, and only the whole name counts.</dd></div>
      <div><dt>${kbd("B")}</dt><dd>In the display grid, start or stop Continuous Grid. In Quick Mode, stay open after each click on a checkbox.</dd></div>
    </dl>
    <p class="kx-small">In Quick Mode search, Z, N and X type letters.</p>
    <h3 id="kx-more-free">In Free Mode</h3>
    <dl class="kx-keys">
      <div><dt>${kbd("R E")}</dt><dd>Right and middle button</dd></div>
      <div><dt>${kbd("Q F")}</dt><dd>Back and Forward button</dd></div>
      <div><dt>${kbd("M ,")}</dt><dd>Scroll up and down</dd></div>
      <div><dt>${kbd(". /")}</dt><dd>Scroll left and right</dd></div>
      <div><dt>${kbd("J")}</dt><dd>Hold to move at a quarter of the speed</dd></div>
      <div><dt>${kbd("K L ;")}</dt><dd>Hold to move 2, 4 or 8 times as fast</dd></div>
      <div><dt>${kbd("G")}</dt><dd>Go back to the grid</dd></div>
    </dl>
    <p class="kx-small">The speed keys change scrolling too, while you hold a scroll key. The pointer stops at the edge of the display. To go to another display, press G, then ${kbd("[")} or ${kbd("]")}.</p>
  </details>
</section>
<section class="kx-section" aria-labelledby="kx-safe">
  <h2 id="kx-safe">You stay in control</h2>
  <ul class="kx-points">
    <li><b>Clicks are off at first.</b> You turn <b>Pointer Actions</b> on or off in Arpino’s menu, and Arpino remembers your choice. While it’s off, every mode only shows the target.</li>
    <li id="kx-release" tabindex="-1"><b>Esc closes the overlay.</b> During a drag, Esc lets go of the item where the pointer is. It doesn’t undo the drag. If the item is still stuck, press ${kbd("⌃⌥⌘P")} or choose <b>Pause Arpino</b> in the menu. Arpino then lets go of every button that it holds.</li>
    <li><b>Arpino looks again right before it clicks a control.</b> If the control isn’t there any more, or if something covers it, Arpino clicks nothing and tells you why. A click at an exact spot acts on whatever is there.</li>
    <li><b>Back to the mouse?</b> A click with the mouse closes every mode. If you move the mouse while Arpino moves an item, Arpino lets go of the item.</li>
    <li><b>Your keys stay on your Mac.</b> Arpino has no network code.</li>
  </ul>
  <details class="kx-fold"><summary>See the checks before a click on a control</summary>
    ${lockPlate}
    ${interlockControls()}
  </details>
</section>
<section class="kx-section" aria-labelledby="kx-limits">
  <h2 id="kx-limits">Good to know</h2>
  <ul class="kx-points">
    <li>Quick Mode labels the controls that an app shares with macOS. Some apps share few or none. If you see “Return for the grid”, press Return. The grid works in every app.</li>
    <li>If a note says “Nothing was clicked”, it also says why. If a page was still moving, wait until it stands still, then choose the control again.</li>
    <li>In a password field, macOS hides your keys from Arpino, so no mode opens. Leave the field and try again.</li>
    <li>The examples use the US layout. In Arpino, the grid stays on the same physical keys on every layout, and the overlay shows the letters that your keyboard has there.</li>
    <li>The examples run in your browser. This page doesn’t send or store your practice keys.</li>
  </ul>
</section>`;

const body = `${css}
<header>
  <div class="kx-head">${markSvg("kx-logo", "Merisi Works")}<h1>Arpino</h1><p class="kx-tagline">Point and click on your Mac with a standard keyboard, including the one built into your laptop.</p><button type="button" class="kx-theme" data-theme-toggle>Use light theme</button></div>
</header>
${screensHtml({ mark, keyboard: keyboardSvg })}
${sections}`;

// The page inlines the pure modules its script uses: the two board layouts,
// the rules for stepping through an example, and Fig 1's gates.
const modelSource = ["layout.mjs", "player.mjs", "interlock.mjs"].map((file) => readFileSync(join(HERE, file), "utf8").replace(/^export /gm, "")).join("\n");
const live = screensLive({ demos: screensData(), down: DOWN });

// The page inlines Anatomy kit code and CSS, so it carries the kit's MIT
// notice itself, unchanged, in a comment right after the doctype.
const LICENSE = readFileSync(join(HERE, "vendor", "anatomy", "LICENSE"), "utf8").trimEnd();
if (/--|<|>/.test(LICENSE)) throw new Error("vendor/anatomy/LICENSE cannot be embedded in an HTML comment as is");
const NOTICE = `<!--\nThis page includes code and styles from Anatomy (https://github.com/wheresryan22/anatomy,\ncommit 1482e8469b0a9e0d8cc18ea2740a01423d29ae80), used under the MIT license below.\nThe Arpino and Merisi Works names and the Merisi mark are not covered by this license.\n\n${LICENSE}\n-->\n`;
const html = k.pageHtml({ title: "Arpino · keyboard to click, illustrated", theme: "dark", body, script: modelSource + "\n" + live + "\n" + interlockLive(interlockConstants()), width: 760 }).replace(/^<!doctype html>/i, (doctype) => `${doctype}\n${NOTICE}`);
if (!html.includes(LICENSE)) throw new Error("MIT notice missing from the built page");
writeFileSync(OUT, html);
console.log(`wrote ${OUT} · ${solids} drawn solids · keys wk ${capsOf("wk").length} / hhkb ${capsOf("hhkb").length} · parts wk ${PARTS.wk} / hhkb ${PARTS.hhkb} · ${(html.length / 1024).toFixed(1)} KB`);
