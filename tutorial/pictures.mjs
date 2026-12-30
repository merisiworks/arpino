#!/usr/bin/env node
// Draws the pictures in the repository's README: one animated SVG per example
// and theme, from the same scenes, keys and frames as the tutorial.
//
//   node pictures.mjs            writes docs/media/*.svg
//   node pictures.mjs --check    fails if a picture is missing or out of date
//
// The animation is plain CSS, with no script. A viewer that does not animate,
// or a reader who asks for reduced motion, sees one still frame.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { SX_DEMOS, SX_SCREEN } from "./screens.mjs";
import { sceneBody, sharedDefs, paintCss, themeVars, keyDoes } from "./figure-screens.mjs";
import { mark } from "./mark.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const OUT = resolve(HERE, "../docs/media");

// Each picture, the frame that it rests on without animation, and an optional
// close-up of a part that is too small to read at the README's width.
export const PICTURES = {
  grid: { still: 1 },
  aim: { still: 5, closeUp: { x: 1148, y: 0, w: 132, h: 66, scale: 4.4, at: [36, 470] } },
  quick: { still: 1 },
  free: { still: 5 },
  drag: { still: 6 },
};

// The tutorial leaves time to read its captions. The pictures have none, so
// they run faster.
const PACE = 0.52;
const FADE = 110;
const CUT = 4; // a change that must look instant
const DEFAULT_GLIDE = 240;

const { w: SW, h: SH } = SX_SCREEN;
const BEZEL = 10;
const STRIP = { gap: 26, cap: 56, label: 26, bottom: 8 };
const WIDTH = SW + 2 * BEZEL;
const HEIGHT = SH + 2 * BEZEL + STRIP.gap + STRIP.cap + STRIP.label + STRIP.bottom;

const n = (value) => +value.toFixed(2);
const esc = (value) => String(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");

// The page behind a README picture belongs to GitHub, so the strip of keys has
// its own colors for each theme.
const STRIP_VARS = {
  dark: "--ink:#e6edf3;--ink2:#9198a1;--cap:#1c2128;--edge:#4b535d;--lip:#0b0e12;--ring:rgba(255,255,255,.16)",
  light: "--ink:#1f2328;--ink2:#59636e;--cap:#ffffff;--edge:#b7bfc8;--lip:#8c959f;--ring:rgba(0,0,0,.22)",
};

// ---- Time ----
// The frames of an example as spans of time. A frame that first shows another
// state, such as a key that is still held, becomes two spans.
export function timeline(demo) {
  const spans = [];
  let t = 0;
  demo.frames.forEach((frame, index) => {
    const key = index - 1; // the key whose press leads to this frame
    const length = Math.max(frame.dwell * PACE, (frame.glide || 0) + 350);
    if (frame.waiting) {
      const ms = frame.waiting.ms;
      spans.push({ from: t, to: t + ms, show: frame.waiting.show, ptr: frame.ptr, glide: frame.glide, key });
      t += ms;
      const rest = frame.glide ? length - ms : length;
      spans.push({ from: t, to: t + rest, show: frame.show, ptr: frame.ptr, glide: 0, key });
      t += rest;
      return;
    }
    spans.push({ from: t, to: t + length, show: frame.show, ptr: frame.ptr, glide: frame.glide, key });
    t += length;
  });
  return { spans, total: t };
}

// ---- Keyframes ----
// Three decimals keep two moments that are 2 ms apart on different keyframes.
const percent = (t, total) => `${+((t / total) * 100).toFixed(3)}%`;

// One looping on/off track. `isOn` says in which spans it is on. Each change
// takes `fade` ms. The last change of the loop leads back to the first state.
function visibility(name, spans, isOn, total, fade) {
  const states = spans.map(isOn);
  const points = [[0, states[0]]];
  states.forEach((on, i) => {
    if (i === 0 || on === states[i - 1]) return;
    points.push([spans[i].from, states[i - 1]], [spans[i].from + fade, on]);
  });
  const last = states[states.length - 1];
  if (last !== states[0]) points.push([total - fade, last]);
  points.push([total, states[0]]);
  return `@keyframes ${name}{${points.map(([t, on]) => `${percent(t, total)}{opacity:${on ? 1 : 0}}`).join("")}}`;
}

function pointerTrack(name, spans, total, straight) {
  const at = ([x, y]) => `transform:translate(${n(x)}px,${n(y)}px)`;
  const ease = straight ? "linear" : "cubic-bezier(.35,0,.2,1)";
  const points = [[0, at(spans[0].ptr)]];
  spans.forEach((span, i) => {
    if (i === 0) return;
    const before = spans[i - 1].ptr;
    if (before[0] === span.ptr[0] && before[1] === span.ptr[1]) return;
    points.push([span.from, `${at(before)};animation-timing-function:${ease}`], [span.from + (span.glide || DEFAULT_GLIDE), at(span.ptr)]);
  });
  const last = spans[spans.length - 1].ptr;
  points.push([total - CUT, at(last)], [total, at(spans[0].ptr)]);
  return `@keyframes ${name}{${points.map(([t, css]) => `${percent(t, total)}{${css}}`).join("")}}`;
}

// ---- The strip of keys ----
const widthOf = (str, size) => [...str].reduce((sum, c) => sum + (/[iljtI.,'’| ]/.test(c) ? 0.3 : /[mwMW⌘⌥]/.test(c) ? 0.88 : /[A-Z]/.test(c) ? 0.68 : 0.55), 0) * size;
const CAP_SIZE = 23;
const LABEL_SIZE = 19;

function keyStrip(demo) {
  const keys = demo.keys.map((key) => {
    const label = keyDoes(key).replace("choose the ", "");
    const cap = Math.max(STRIP.cap, widthOf(key.cap, CAP_SIZE) + 34, key.cap === "Space" ? 150 : 0);
    return { cap: key.cap, label, capWidth: cap, width: Math.max(cap, widthOf(label, LABEL_SIZE)) };
  });
  const free = WIDTH - 40 - keys.reduce((sum, key) => sum + key.width, 0);
  const gap = Math.min(46, free / Math.max(1, keys.length - 1));
  const used = keys.reduce((sum, key) => sum + key.width, 0) + gap * (keys.length - 1);
  let x = (WIDTH - used) / 2;
  const top = SH + 2 * BEZEL + STRIP.gap;
  let previous = null; // the right edge of the cap before this one
  return keys.map((key, i) => {
    const mid = x + key.width / 2;
    const left = mid - key.capWidth / 2;
    const cap = (cls) => `<rect class="${cls}" x="${n(left)}" y="${top}" width="${n(key.capWidth)}" height="${STRIP.cap - 5}" rx="10"/><text class="${cls}-t" x="${n(mid)}" y="${top + 34}" font-size="${CAP_SIZE}" text-anchor="middle">${esc(key.cap)}</text>`;
    const then = previous === null ? "" : `<text class="then" x="${n((previous + left) / 2)}" y="${top + 33}" font-size="${CAP_SIZE}" text-anchor="middle">›</text>`;
    previous = left + key.capWidth;
    x += key.width + gap;
    return `${then}<g class="key" data-k="${i}"><rect class="lip" x="${n(left)}" y="${top + 5}" width="${n(key.capWidth)}" height="${STRIP.cap - 5}" rx="10"/><g class="top" data-c="${i}">${cap("cap")}<g class="hit" data-h="${i}">${cap("lit")}</g></g><text class="does" x="${n(mid)}" y="${top + STRIP.cap + 22}" font-size="${LABEL_SIZE}" text-anchor="middle">${esc(key.label)}</text></g>`;
  }).join("");
}

function keyTracks(demo, spans, total) {
  const css = [];
  demo.keys.forEach((key, i) => {
    const mine = spans.filter((span) => span.key === i);
    const from = mine[0].from;
    const to = mine[mine.length - 1].to;
    const down = key.hold ? Math.max(300, mine[0].glide || 0) : 190;
    css.push(
      visibility(`h${i}`, spans, (span) => span.key === i, total, 60),
      `@keyframes k${i}{0%{opacity:.5}${percent(from - CUT, total)}{opacity:.5}${percent(from + 60, total)}{opacity:1}${percent(total - FADE, total)}{opacity:1}100%{opacity:.5}}`,
      `@keyframes c${i}{0%,${percent(from - 70, total)}{transform:none}${percent(from, total)},${percent(from + down, total)}{transform:translateY(4px)}${percent(Math.min(to, from + down + 90), total)},100%{transform:none}}`,
      `[data-h="${i}"]{animation-name:h${i}}[data-k="${i}"]{animation-name:k${i}}[data-c="${i}"]{animation-name:c${i}}`,
    );
  });
  return css.join("\n");
}

// ---- One picture ----
export function picture(id, theme) {
  const demo = SX_DEMOS[id];
  const { still, closeUp } = PICTURES[id];
  const { spans, total } = timeline(demo);
  const resting = demo.frames[still];
  const body = sceneBody(id, mark);
  const names = [...new Set([...body.matchAll(/data-l="([^"]+)"/g)].map((match) => match[1]))];
  const fade = id === "aim" ? CUT : FADE; // Fine aim must never show two outlines at once

  // Layers that come and go together share one track.
  const tracks = new Map();
  const drop = spans[spans.length - 1];
  for (const name of names) {
    if (name === "carried" || name === "landed") continue;
    const pattern = spans.map((span) => (span.show.includes(name) ? 1 : 0)).join("");
    if (/^1+$/.test(pattern)) continue;
    if (!tracks.has(pattern)) tracks.set(pattern, []);
    tracks.get(pattern).push(name);
  }
  const css = [];
  let index = 0;
  for (const [pattern, layers] of tracks) {
    css.push(visibility(`v${index}`, spans, (span) => pattern[spans.indexOf(span)] === "1", total, fade), `${layers.map((name) => `[data-l="${name}"]`).join(",")}{animation-name:v${index}}`);
    index++;
  }
  if (names.includes("carried")) {
    // The card rides with the pointer. When it arrives, the board takes it.
    const end = drop.from + drop.glide + 60;
    css.push(
      `@keyframes carry{0%,${percent(drop.from, total)}{opacity:0}${percent(drop.from + CUT, total)},${percent(end, total)}{opacity:1}${percent(end + 180, total)},100%{opacity:0}}`,
      `@keyframes land{0%,${percent(end, total)}{opacity:0}${percent(end + 180, total)},${percent(total - FADE, total)}{opacity:1}100%{opacity:0}}`,
      '[data-l="carried"]{animation-name:carry}[data-l="landed"]{animation-name:land}',
    );
  }
  css.push(pointerTrack("ptr", spans, total, id === "free"), "[data-sx-ptr]{animation-name:ptr}", keyTracks(demo, spans, total));

  const rest = names.filter((name) => resting.show.includes(name) && name !== "carried");
  const defs = sharedDefs().replace(/^<svg[^>]*><defs>/, "").replace(/<\/defs><\/svg>$/, "").trim();
  const inset = closeUp
    ? (() => {
      const { x, y, w, h, scale, at: [left, top] } = closeUp;
      const box = { x: left, y: top, w: w * scale, h: h * scale };
      return `<g class="inset"><rect class="inset-edge" x="${n(box.x - 5)}" y="${n(box.y - 5)}" width="${n(box.w + 10)}" height="${n(box.h + 10)}" rx="16"/><svg x="${n(box.x)}" y="${n(box.y)}" width="${n(box.w)}" height="${n(box.h)}" viewBox="${x} ${y} ${w} ${h}"><use href="#scene"/></svg><text class="inset-t" x="${n(box.x)}" y="${n(box.y - 18)}" font-size="21">Close-up of the top right corner</text></g>`;
    })()
    : "";

  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${WIDTH} ${HEIGHT}" width="${WIDTH}" height="${HEIGHT}" role="img" aria-label="${esc(demo.alt)}">
<!-- Made by the tutorial's pictures.mjs. Change the scene there, not here. -->
<style>
svg{${themeVars.dark}${theme === "light" ? ";" + themeVars.light : ""};${STRIP_VARS[theme]};font-family:ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
${paintCss.replace(/\/\*[\s\S]*?\*\/\n?/g, "")}
.sx-l{opacity:0}
${rest.map((name) => `[data-l="${name}"]`).join(",")}{opacity:1}
.edge{fill:#050506;stroke:var(--ring)}
.cap{fill:var(--cap);stroke:var(--edge);stroke-width:1.5}
.lip{fill:var(--lip)}
.cap-t{fill:var(--ink);font-weight:650}
.lit{fill:var(--sx-key);stroke:var(--sx-key);stroke-width:1.5}
.lit-t{fill:var(--sx-key-ink);font-weight:650}
.does,.then{fill:var(--ink2)}
.hit{opacity:0}
.inset-edge{fill:#050506;stroke:#f8fafc;stroke-width:2}
.inset-t{fill:#f8fafc;font-weight:650;paint-order:stroke;stroke:#050506;stroke-width:5}
@media (prefers-reduced-motion:no-preference){
.sx-l,.key,.top,.hit,.sx-ptr{animation-duration:${Math.round(total)}ms;animation-iteration-count:infinite;animation-timing-function:linear}
${css.join("\n")}
}
</style>
<defs>
${defs}
<clipPath id="screen"><rect width="${SW}" height="${SH}" rx="10"/></clipPath>
</defs>
<rect class="edge" x=".5" y=".5" width="${WIDTH - 1}" height="${SH + 2 * BEZEL - 1}" rx="19"/>
<g transform="translate(${BEZEL} ${BEZEL})"><g clip-path="url(#screen)"><g id="scene">${body.replace(/style="transform:translate\([^"]*\)"/, `style="transform:translate(${resting.ptr[0]}px,${resting.ptr[1]}px)"`)}</g>${inset}</g></g>
${keyStrip(demo)}
</svg>
`;
}

export const fileName = (id, theme) => `${id}-${theme}.svg`;
export const everyPicture = () => Object.keys(PICTURES).flatMap((id) => ["dark", "light"].map((theme) => ({ name: fileName(id, theme), svg: picture(id, theme) })));

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const check = process.argv.includes("--check");
  const stale = [];
  if (!check) mkdirSync(OUT, { recursive: true });
  for (const { name, svg } of everyPicture()) {
    const path = join(OUT, name);
    if (check) {
      if (!existsSync(path) || readFileSync(path, "utf8") !== svg) stale.push(relative(process.cwd(), path));
    } else {
      writeFileSync(path, svg);
      console.log(`${relative(process.cwd(), path)}  ${(svg.length / 1024).toFixed(1)} KB`);
    }
  }
  if (stale.length) {
    console.error(`Out of date: ${stale.join(", ")}\nRun: node pictures.mjs`);
    process.exit(1);
  }
}
