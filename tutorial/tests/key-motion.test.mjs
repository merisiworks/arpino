import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
const data = JSON.parse(execFileSync(process.execPath, [fileURLToPath(new URL("../build.mjs", import.meta.url)), "--key-motion-json"], { encoding: "utf8", maxBuffer: 4e6 }));
const close = (a, b) => assert.ok(Math.abs(a - b) < 1e-9, `${a} != ${b}`);
const point = (shape, xy, z) => shape.F.o.map((n, i) => n + shape.F.u[i] * xy[0] + shape.F.v[i] * xy[1] + shape.F.a[i] * z);
for (const [id, poses] of Object.entries(data.boards)) {
  const full = new Map(poses[1].map((it) => [it.name, it]));
  test(`${id}: every full-travel cap retains its exact height and translates every vertex along the real normal`, () => {
    const caps = poses[0].filter((it) => it.name.includes(".key."));
    assert.equal(caps.length, id === "wk" ? 61 : 60);
    for (const rest of caps) {
      const a = rest.shapes[0], b = full.get(rest.name).shapes[0];
      close(b.s1 - b.s0, a.s1 - a.s0);
      close(b.s0, a.s0 - data.travel);
      assert.deepEqual(b.poly, a.poly);
      for (const xy of a.poly) for (const [az, bz] of [[a.s0, b.s0], [a.s1, b.s1]]) {
        const p = point(a, xy, az), q = point(b, xy, bz);
        q.forEach((n, i) => close(n - p[i], -data.normal[i] * data.travel));
      }
      const moved = full.get(rest.name).svg;
      assert.ok(moved.includes(`transform="translate(${data.down.join(" ")})"`), `${rest.name}: actual full-travel SVG must translate the entire original cap`);
    }
  });
}

for (const [id, poses] of Object.entries(data.boards)) {
  test(`${id}: switch stems support the unchanged caps at rest/full travel with fixed bases and exact rendered endpoints`, () => {
    for (const pose of poses) {
      const caps = new Map(pose.filter((it) => it.name.includes(".key.")).map((it) => [it.name.replace(".key.", ".switch."), it.shapes[0]]));
      const stems = pose.filter((it) => it.name.includes(".switch."));
      assert.equal(stems.length, caps.size);
      for (const stem of stems) {
        const shape = stem.shapes[0]; close(shape.s1, caps.get(stem.name).s0);
        assert.ok(shape.s1 - shape.s0 >= 0.8 - 1e-9);
        const rest = poses[0].find((it) => it.name === stem.name).shapes[0]; close(shape.s0, rest.s0);
        assert.ok(stem.svg.includes("data-rest="));
        for (const path of stem.svg.matchAll(/d="([^"]*)" data-rest="([^"]*)" data-full="([^"]*)"/g)) {
          const actual = path[1].match(/-?\d*\.?\d+/g).map(Number);
          const expected = pose === poses[0] ? path[2].match(/-?\d*\.?\d+/g).map(Number) : path[3].split(",").map(Number);
          assert.deepEqual(actual, expected);
        }
      }
      assert.equal(caps.size, id === "wk" ? 61 : 60);
    }
  });
}
