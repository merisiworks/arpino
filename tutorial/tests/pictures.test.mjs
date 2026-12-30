// The README pictures: always current, valid on their own, and complete.
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { SX_DEMOS } from "../screens.mjs";
import { PICTURES, everyPicture, fileName, picture, timeline } from "../pictures.mjs";

const MEDIA = new URL("../../docs/media/", import.meta.url);

// Browsers read an SVG image as XML, which is stricter than HTML: every tag
// must close, and every attribute needs a quoted value.
function assertWellFormed(svg, name) {
  const open = [];
  for (const [, comment, close, tag, attributes, self] of svg.matchAll(/<(?:(!--[\s\S]*?--)|(\/)?([a-zA-Z][\w:]*)((?:"[^"]*"|[^">])*?)(\/)?)>/g)) {
    if (comment) continue;
    if (close) {
      assert.equal(open.pop(), tag, `${name}: </${tag}> closes the wrong element`);
      continue;
    }
    assert.match(attributes, /^(?:\s+[\w:-]+="[^"<]*")*\s*$/, `${name}: <${tag}> has an attribute with no quoted value`);
    if (!self) open.push(tag);
  }
  assert.deepEqual(open, [], `${name}: some elements never close`);
  assert.doesNotMatch(svg.replace(/&(?:amp|lt|gt|quot|#\d+);/g, ""), /&/, `${name}: a bare &`);
}

test("the committed pictures are what the generator writes", () => {
  for (const { name, svg } of everyPicture()) {
    const file = new URL(name, MEDIA);
    assert.ok(existsSync(file), `docs/media/${name} is missing. Run: node pictures.mjs`);
    assert.ok(readFileSync(file, "utf8") === svg, `docs/media/${name} is out of date. Run: node pictures.mjs`);
  }
});

test("a picture is valid XML and loads nothing else", () => {
  for (const { name, svg } of everyPicture()) {
    assertWellFormed(svg, name);
    assert.doesNotMatch(svg, /<script|<foreignObject|\son\w+=/, name);
    const outside = [...svg.matchAll(/(?:href="|url\()([^")]*)/g)].map((match) => match[1]).filter((target) => !target.startsWith("#"));
    assert.deepEqual(outside, [], `${name} refers to something outside itself`);
  }
});

test("each key press starts its own span, in order", () => {
  for (const id of Object.keys(PICTURES)) {
    const demo = SX_DEMOS[id];
    const { spans, total } = timeline(demo);
    assert.deepEqual([...new Set(spans.map((span) => span.key))], [-1, ...demo.keys.keys()], id);
    spans.forEach((span, i) => assert.equal(span.from, i ? spans[i - 1].to : 0, `${id}: span ${i}`));
    assert.equal(spans.at(-1).to, total, id);
  }
});

test("a reader who asks for reduced motion gets one still frame", () => {
  for (const [id, { still }] of Object.entries(PICTURES)) {
    const svg = picture(id, "dark");
    const animated = svg.slice(svg.indexOf("@media (prefers-reduced-motion:no-preference)"), svg.indexOf("</style>"));
    const always = svg.slice(0, svg.indexOf("@media (prefers-reduced-motion:no-preference)"));
    assert.match(animated, /animation-duration/, id);
    assert.doesNotMatch(always, /animation|@keyframes/, `${id} moves outside the media query`);
    for (const name of SX_DEMOS[id].frames[still].show) assert.ok(always.includes(`[data-l="${name}"]`), `${id}: the still frame hides ${name}`);
  }
});

test("every keyframe track runs from 0% to 100% without going back", () => {
  for (const { name, svg } of everyPicture()) {
    for (const [, track, body] of svg.matchAll(/@keyframes (\w+)\{((?:[^{}]+\{[^{}]*\})+)\}/g)) {
      const stops = [...body.matchAll(/([\d.%,]+)\{/g)].flatMap((match) => match[1].split(",").map(parseFloat));
      assert.equal(stops[0], 0, `${name} ${track}`);
      assert.equal(stops.at(-1), 100, `${name} ${track}`);
      for (let i = 1; i < stops.length; i++) assert.ok(stops[i] > stops[i - 1], `${name} ${track}: ${stops[i - 1]}% then ${stops[i]}%`);
    }
  }
});

test("the README shows each picture in both themes, and nothing that is missing", () => {
  const readme = readFileSync(new URL("../../README.md", import.meta.url), "utf8");
  for (const id of Object.keys(PICTURES)) {
    for (const theme of ["dark", "light"]) assert.ok(readme.includes(`docs/media/${fileName(id, theme)}`), `README.md does not show ${fileName(id, theme)}`);
  }
  for (const [, name] of readme.matchAll(/docs\/media\/([\w.-]+)/g)) assert.ok(existsSync(new URL(name, MEDIA)), `README.md shows docs/media/${name}, which does not exist`);
});
