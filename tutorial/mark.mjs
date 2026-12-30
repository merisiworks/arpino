// The Merisi mark, ready to place inside another SVG. Its paths take the
// color of the element around them.
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("./assets/merisi-mark-white.svg", import.meta.url), "utf8");

export const mark = {
  view: source.match(/viewBox="([^"]+)"/)[1].split(/\s+/).map(Number),
  inner: source.replace(/^[\s\S]*?<svg[^>]*>/, "").replace(/<\/svg>\s*$/, "").replace(/fill="#fff"/g, 'fill="currentColor"'),
};
