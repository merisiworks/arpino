// "How it works": flat, front-on Mac screens with a simplified drawing of
// Arpino's overlay (dark tint, lettered chips, the one-row and fine-grid steps,
// the green outline on a found control), using the overlay's configured colors
// where practical. The apps underneath are generic stand-ins. Frames, letters,
// captions and status lines come from screens.mjs, so the drawing cannot
// disagree with the words.
import {
  SX_KEYS, SX_FINE, SX_SCREEN, SX_CELL, sxCap,
  SX_REPLY, SX_MAIL_BUTTONS, SX_GRID_TARGET, SX_GRID_AT,
  SX_AIM_AT, SX_SWATCHES, SX_ORANGE,
  SX_QUICK_TARGETS, SX_QUICK_PICK, SX_PLAY, SX_FREE_START, SX_DEMOS, SX_DEMO_ORDER,
  SX_BOARD, SX_DRAG_CARD, SX_DRAG_GAP, SX_DRAG_FROM, SX_DRAG_FROM_AT, SX_DRAG_TO_AT, SX_WRONG_ROW,
} from "./screens.mjs";
import { longest } from "./longest.mjs";
import { PLAYER_DONE, playerAside } from "./player.mjs";

const { w: SW, h: SH } = SX_SCREEN;
const { w: CW, h: CH } = SX_CELL;
const n = (value) => +value.toFixed(2);
const esc = (value) => String(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");
const rect = (x, y, w, h, r, cls, extra = "") => `<rect class="${cls}" x="${n(x)}" y="${n(y)}" width="${n(w)}" height="${n(h)}"${r ? ` rx="${r}"` : ""}${extra ? " " + extra : ""}/>`;
const text = (x, y, str, cls, size, extra = "") => `<text class="${cls}" x="${n(x)}" y="${n(y)}" font-size="${size}"${extra ? " " + extra : ""}>${esc(str)}</text>`;
const line = (d, cls = "sx-rule") => `<path class="${cls}" d="${d}"/>`;
const END = 'text-anchor="end"';
const MID = 'text-anchor="middle"';
// A layer is shown or hidden as a whole by the frame being played.
const layer = (name, inner) => `<g class="sx-l" data-l="${name}">${inner}</g>`;

// ---- Mac furniture ----
function menuBar(app, menus, mark) {
  const out = [rect(0, 0, SW, 28, 0, "sx-menubar")];
  let x = 20;
  out.push(text(x, 19, app, "sx-t sx-b", 14));
  x += app.length * 8.6 + 18;
  for (const menu of menus) {
    out.push(text(x, 19, menu, "sx-t", 14));
    x += menu.length * 7.5 + 20;
  }
  // Arpino lives in the menu bar; this is where Pointer Actions is turned on.
  out.push(`<g class="sx-menumark" transform="translate(1158 6) scale(${n(16 / mark.view[3])})">${mark.inner}</g>`);
  out.push(text(SW - 18, 19, "Wed 9:41", "sx-t", 14, END));
  return out.join("");
}

function windowShell({ x, y, w, h }, sideW) {
  const r = 12;
  const side = `M${x + r} ${y}H${x + sideW}V${y + h}H${x + r}A${r} ${r} 0 0 1 ${x} ${y + h - r}V${y + r}A${r} ${r} 0 0 1 ${x + r} ${y}Z`;
  return [
    rect(x - 6, y + 4, w + 12, h + 14, 18, "sx-shadow sx-shadow-far"),
    rect(x - 1, y + 2, w + 2, h + 5, 13, "sx-shadow"),
    rect(x, y, w, h, r, "sx-win"),
    `<path class="sx-side" d="${side}"/>`,
    line(`M${x + sideW} ${y}V${y + h}`),
    ...["#ff5f57", "#febc2e", "#28c840"].map((fill, i) => `<circle cx="${x + 24 + i * 20}" cy="${y + 26}" r="6.5" fill="${fill}"/>`),
  ].join("");
}

const sideItem = (x, y, w, name, selected = false) =>
  (selected ? rect(x, y, w, 32, 8, "sx-selsoft") : "") + rect(x + 12, y + 9, 16, 14, 3.5, "sx-ico") + text(x + 38, y + 21, name, "sx-t", 14);

const button = ({ x, y, w, h }, label, cls = "sx-btn", size = 14.5) =>
  rect(x, y, w, h, 8, cls) + text(x + w / 2, y + h / 2 + size * 0.35, label, cls === "sx-btn-on" ? "sx-t-on sx-b" : "sx-t sx-b", size, MID);

// A yellow ring is the page pointing at something. It is not part of Arpino.
// A dark stroke under it keeps it visible on light windows.
const see = (name, x, y, w, h, r) => layer(name, rect(x - 3.5, y - 3.5, w + 7, h + 7, r + 3, "sx-see-back") + rect(x - 3.5, y - 3.5, w + 7, h + 7, r + 3, "sx-see"));

// Arpino's marks have a dark stroke under them too: a crosshair where a click
// would land, and an outline around a control.
const twice = (cls, draw) => draw(`${cls}-back`) + draw(cls);
const reticle = (x, y) => twice("sx-ret", (cls) => `<path class="${cls}" transform="translate(${n(x)} ${n(y)})" d="M-8 0H8M0 -8V8M-6 0a6 6 0 1 0 12 0a6 6 0 1 0 -12 0"/>`);
const outline = ({ x, y, w, h }) => twice("sx-found", (cls) => rect(x - 3, y - 3, w + 6, h + 6, 4, cls));

const pointer = ([x, y], inner = "") =>
  `<g class="sx-ptr" data-sx-ptr="" style="transform:translate(${x}px,${y}px)">${inner}<path class="sx-arrow" d="M0 0V23L6 17.5L10.3 27L14.2 25.2L10 16H18Z"/></g>`;

// ---- Arpino's overlay ----
// The app's status line is not drawn here: at the page's size it would be too
// small to read and would cover the bottom row of letters. The page prints it
// as text under the picture (screens.mjs, SX_STATUS).
const fullChip = ({ row, col }) => [col * CW + 20, row * CH + 13, 40, 24, 6];
const rowChip = ({ row, col }) => [col * CW + 26, row * CH + 13, 28, 24, 6];
const fineAt = ({ row, col }) => fineGrid(row, col) + reticle(col * CW + CW / 2, row * CH + CH / 2);
const FULL = '<use href="#sx-full"/>';
const dim = () =>
  rect(0, 0, SW, SH, 0, "sx-tint")
  + `<path class="sx-gridline" d="${Array.from({ length: 15 }, (_, i) => `M${(i + 1) * CW} 0V${SH}M0 ${(i + 1) * CH}H${SW}`).join("")}"/>`
  + rect(5, 5, SW - 10, SH - 10, 10, "sx-glow sx-glow-wide") + rect(3, 3, SW - 6, SH - 6, 10, "sx-glow");

function rowBand(row) {
  const y = row * CH;
  const out = [rect(0, y, SW, CH, 0, "sx-rowband"), `<path class="sx-gridline" d="${Array.from({ length: 15 }, (_, i) => `M${(i + 1) * CW} ${y}V${y + CH}`).join("")}"/>`];
  SX_KEYS.forEach((key, c) => out.push(rect(c * CW + 26, y + 13, 28, 24, 6, "sx-chip") + text(c * CW + 40, y + 30, sxCap(key), "sx-chip-t", 14, MID)));
  return out.join("") + reticle(SW / 2, y + CH / 2);
}

const faintGrid = ({ row, col }) => `<g opacity="0.35">${fineGrid(row, col)}</g>`;

function fineGrid(row, col) {
  const x0 = col * CW;
  const y0 = row * CH;
  const fw = CW / 4;
  const fh = CH / 4;
  const out = [rect(x0, y0, CW, CH, 3, "sx-fineback")];
  SX_FINE.forEach((keys, i) => keys.forEach((key, j) =>
    out.push(rect(x0 + j * fw + 1, y0 + i * fh + 0.9, fw - 2, fh - 1.8, 2.4, "sx-chip") + text(x0 + j * fw + fw / 2, y0 + i * fh + 9.4, sxCap(key), "sx-fine-t", 8.9, MID))));
  return out.join("");
}

// Drawn once and reused: the 256 two-letter labels of the full grid.
export function sharedDefs() {
  const rows = SX_KEYS.map((rowKey, r) =>
    `<text class="sx-chip-t" y="${r * CH + 30}" font-size="14" text-anchor="middle">${SX_KEYS.map((colKey, c) => `<tspan x="${c * CW + 40}">${esc(sxCap(rowKey) + sxCap(colKey))}</tspan>`).join("")}</text>`).join("");
  return `<svg class="sx-defs" width="0" height="0" aria-hidden="true" focusable="false"><defs>
<linearGradient id="sx-wall" x1="0" y1="0" x2="1" y2="1"><stop offset="0" style="stop-color:var(--sx-wall-a)"/><stop offset="1" style="stop-color:var(--sx-wall-b)"/></linearGradient>
<linearGradient id="sx-glow" gradientUnits="userSpaceOnUse" x1="0" y1="${SH}" x2="${SW}" y2="0"><stop offset="0" stop-color="#f59e0b"/><stop offset=".38" stop-color="#ec4899"/><stop offset=".72" stop-color="#8b5cf6"/><stop offset="1" stop-color="#3b82f6"/></linearGradient>
<linearGradient id="sx-art" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fb923c"/><stop offset=".55" stop-color="#e11d74"/><stop offset="1" stop-color="#6d28d9"/></linearGradient>
<pattern id="sx-chips" width="${CW}" height="${CH}" patternUnits="userSpaceOnUse">${rect(20, 13, 40, 24, 6, "sx-chip")}</pattern>
<g id="sx-full"><rect width="${SW}" height="${SH}" fill="url(#sx-chips)"/>${rows}</g>
</defs></svg>`;
}

// ---- Mail: the Grid ----
function mailScene(mark, undo = false) {
  const W = { x: 70, y: 48, w: 1140, h: 722 };
  const out = [rect(0, 0, SW, SH, 0, "sx-wall"), menuBar("Mail", ["File", "Edit", "View", "Mailbox", "Message", "Window"], mark), windowShell(W, 180)];
  out.push(text(92, 128, "Mailboxes", "sx-t2 sx-b", 12));
  ["Inbox", "Drafts", "Sent", "Archive", "Junk", "Trash"].forEach((name, i) => out.push(sideItem(80, 138 + i * 34, 160, name, i === 0)));
  out.push(text(228, 159, "3", "sx-t2", 13, END));
  // Toolbar
  out.push(text(272, 81, "Inbox", "sx-t sx-b", 17), text(330, 81, "3 unread", "sx-t2", 13));
  out.push(button({ x: 880, y: 61, w: 58, h: 28 }, "New", "sx-btn", 13.5), rect(950, 61, 240, 28, 8, "sx-field"), text(964, 80, "Search", "sx-t2", 13.5));
  out.push(line(`M250 100H${W.x + W.w}`), line("M560 100V770"));
  // Message list
  const mails = [
    ["Maya", "9:12", "Lunch on Friday?", "Hi! Are you free for lunch on Friday, aro…"],
    ["Design team", "8:47", "Mockups ready for review", "The new icons are in the shared folder."],
    ["Travel desk", "Yesterday", "Your itinerary", "Flight details and hotel confirmation."],
    ["Book club", "Yesterday", "Next month's pick", "We voted, and the winner is a mystery."],
    ["Library", "Monday", "Due date reminder", "Two items are due back next week."],
    ["Sam", "Monday", "Photos from the hike", "Finally sorted through them all."],
    ["Bike shop", "Sunday", "Your service is booked", "See you on Thursday at ten."],
  ];
  mails.forEach(([from, when, subject, preview], i) => {
    const y = 104 + i * 94;
    const on = i === 0 ? "-on" : "";
    if (i === 0) out.push(rect(258, y, 294, 88, 9, "sx-sel"));
    else out.push(line(`M270 ${y - 3}H544`));
    out.push(text(272, y + 27, from, `sx-t${on} sx-b`, 14.5), text(540, y + 27, when, `sx-t2${on}`, 12, END), text(272, y + 48, subject, `sx-t${on}`, 13.5), text(272, y + 69, preview, `sx-t2${on}`, 13));
  });
  // Reading pane
  const px = SX_REPLY.x;
  out.push(text(px, 154, "Lunch on Friday?", "sx-t sx-b", 25));
  out.push(`<circle class="sx-avatar" cx="${px + 19}" cy="198" r="19"/>`, text(px + 19, 203.5, "M", "sx-t-on sx-b", 15, MID), text(px + 50, 194, "Maya", "sx-t sx-b", 15), text(px + 50, 213, "to you", "sx-t2", 13), text(1174, 194, "Today, 9:12", "sx-t2", 13, END));
  out.push(line(`M${px} 236H1174`));
  ["Hi! Are you free for lunch on Friday, around noon?", "There is a new noodle place by the park that everyone", "keeps talking about. I can book a table if you are in.", "", "Maya"].forEach((str, i) => { if (str) out.push(text(px, 274 + i * 27, str, "sx-t", 15.5)); });
  out.push(...SX_MAIL_BUTTONS.map((b) => button(b, b.label)));
  if (undo) {
    // The Undo example never clicks, so Reply is plain and only the grid, one wrong row and the status line come and go.
    out.push(button(SX_REPLY, "Reply"), layer("dim", dim()), layer("labels", FULL), layer("rowbad", rowBand(SX_KEYS.indexOf(SX_WRONG_ROW.toLowerCase()))));
    return out.join("");
  }
  out.push(layer("idle", button(SX_REPLY, "Reply")));
  out.push(layer("clicked", button(SX_REPLY, "Reply", "sx-btn-on")
    + rect(px, 606, 572, 136, 10, "sx-field") + text(px + 18, 633, "To: Maya", "sx-t2", 13.5) + text(px + 18 + 572 - 36, 633, "Re: Lunch on Friday?", "sx-t2", 13.5, END)
    + line(`M${px + 1} 646H${px + 571}`) + rect(px + 18, 662, 1.8, 21, 0, "sx-caret")));
  // Arpino
  out.push(layer("dim", dim()), layer("labels", FULL), layer("row", rowBand(SX_GRID_AT.row)));
  out.push(layer("target", faintGrid(SX_GRID_AT) + outline(SX_REPLY) + reticle(SX_GRID_TARGET.x, SX_GRID_TARGET.y)));
  out.push(see("see-full", ...fullChip(SX_GRID_AT)), see("see-row", ...rowChip(SX_GRID_AT)));
  return out.join("");
}

// ---- Posters: fine aim ----
// A full-screen editor puts the palette in the top row of the display.
// Both the large drawing and its crop show the choice and its effect.
function posterScene() {
  const out = [
    rect(0, 0, SW, SH, 0, "sx-side"),
    rect(0, 0, SW, 56, 0, "sx-win"),
    text(24, 34, "Posters", "sx-t sx-b", 18),
    text(SW / 2, 34, "Solstice", "sx-t sx-b", 17, MID),
    text(1190, 34, "Sky", "sx-t", 16, END),
    rect(150, 92, 980, 670, 4, "sx-print-paper"),
    ...SX_SWATCHES.map(({ x, y, color }) => rect(x - 11, y - 7, 22, 14, 3, "sx-swatch", `fill="${color}"`)),
  ];
  const sky = ({ x, y, color }) => rect(172, 114, 936, 562, 0, "sx-sky", `fill="${color}"`)
    + `<path d="M${x - 4} ${y}l3 3 5-6" fill="none" stroke="#101827" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>`;
  out.push(layer("blue", sky(SX_SWATCHES[3])), layer("orange", sky(SX_ORANGE)));
  // Screen-printed alpine landscape. The foreground stays fixed as the sky changes.
  out.push(`<g fill="#172d46">
    <circle cx="805" cy="332" r="133" fill="#fff2c9"/>
    <path d="M172 400L300 335L404 377L542 296L672 389L804 419L974 331L1108 393V676H172Z" fill="#547b95"/>
    <path d="M172 302L320 425L465 464L598 537L722 485L821 490L1108 360V676H172Z" fill="#31506b"/>
    <path d="M172 485L338 516L469 574L662 595L821 538L981 482L1108 419V676H172Z"/>
    <text x="190" y="238" font-size="101" font-weight="720" letter-spacing="-5">Solstice</text>
    <text x="174" y="731" font-size="23" font-weight="620">Summer in the Alps</text>
    <text x="1106" y="731" text-anchor="end" font-size="23">21 June</text>
  </g>`);
  const marked = ({ x, y }) => outline({ x: x - 11, y: y - 7, w: 22, h: 14 }) + reticle(x, y);
  out.push(layer("dim", dim()), layer("labels", FULL), layer("row", rowBand(SX_AIM_AT.row)),
    see("see-full", ...fullChip(SX_AIM_AT)), see("see-row", ...rowChip(SX_AIM_AT)),
    layer("fine", fineGrid(SX_AIM_AT.row, SX_AIM_AT.col)),
    see("see-fine", SX_ORANGE.x - CW / 8 + 1, SX_ORANGE.y - CH / 8 + 0.9, CW / 4 - 2, CH / 4 - 1.8, 2.4),
    layer("target", faintGrid(SX_AIM_AT) + marked(SX_SWATCHES[0])), layer("orange-target", marked(SX_ORANGE)));
  return out.join("");
}

// ---- Files: Quick Mode ----
function filesScene(mark) {
  const W = { x: 140, y: 84, w: 1000, h: 640 };
  const MAIN = 430; // left edge of the file list; the sidebar is wide enough that a centered label clears the folder names
  const at = Object.fromEntries(SX_QUICK_TARGETS.map((target) => [target.id, target]));
  const out = [rect(0, 0, SW, SH, 0, "sx-wall"), menuBar("Files", ["File", "Edit", "View", "Go", "Window"], mark), windowShell(W, MAIN - W.x)];
  out.push(text(162, 158, "Favorites", "sx-t2 sx-b", 12));
  const places = [["recents", "Recents"], ["documents", "Documents"], ["downloads", "Downloads"], ["desktop", "Desktop"], ["pictures", "Pictures"]];
  const sidebar = (selected) => places.map(([id, name]) => sideItem(at[id].x, at[id].y, at[id].w, name, id === selected)).join("");
  // Toolbar
  out.push(rect(at.back.x, at.back.y, at.back.w, at.back.h, 7, "sx-btn"), line(`M${at.back.x + 19} ${at.back.y + 8}l-6 6l6 6`, "sx-glyph"));
  out.push(`<g opacity=".35">${rect(at.back.x + 36, 96, 32, 28, 7, "sx-btn")}${line(`M${at.back.x + 49} 104l6 6l-6 6`, "sx-glyph")}</g>`);
  out.push(button(at.share, "Share", "sx-btn", 13.5), rect(at.search.x, at.search.y, at.search.w, at.search.h, 8, "sx-field"), text(at.search.x + 14, at.search.y + 19, "Search", "sx-t2", 13.5));
  out.push(line(`M${MAIN} 136H${W.x + W.w}`), text(MAIN + 26, 155, "Name", "sx-t2 sx-b", 12), text(820, 155, "Date modified", "sx-t2 sx-b", 12), text(1020, 155, "Size", "sx-t2 sx-b", 12), line(`M${MAIN} 164H${W.x + W.w}`));
  const rows = (files) => files.map(([name, date, size], i) => {
    const y = 164 + i * 40;
    return (i % 2 ? rect(MAIN + 10, y, 690, 40, 6, "sx-stripe") : "") + rect(MAIN + 26, y + 10, 15, 20, 3, "sx-ico") + text(MAIN + 54, y + 25, name, "sx-t", 14.5) + text(820, y + 25, date, "sx-t2", 13) + text(1020, y + 25, size, "sx-t2", 13);
  }).join("");
  out.push(layer("docs", sidebar("documents") + text(MAIN + 104, 116, "Documents", "sx-t sx-b", 17)
    + rows([["Budget.xlsx", "Today, 9:02", "48 KB"], ["Holiday plans.docx", "Yesterday", "112 KB"], ["Invoice March.pdf", "3 March", "220 KB"], ["Meeting notes.txt", "28 February", "4 KB"], ["Presentation.key", "21 February", "6.1 MB"]])));
  out.push(layer("dl", sidebar("downloads") + text(MAIN + 104, 116, "Downloads", "sx-t sx-b", 17)
    + rows([["Boarding pass.pdf", "Today, 8:40", "96 KB"], ["Photo 0412.jpg", "Yesterday", "2.4 MB"], ["Recipe book.epub", "2 March", "1.8 MB"], ["Timetable.pdf", "27 February", "310 KB"]])));
  // Arpino
  const chip = ({ key, label: { x, y, w, h } }, cls = "sx-quick-chip") => {
    const [corner, size] = h < 24 ? [4, 11] : [7, 15];
    return rect(x, y, w, h, corner, cls) + text(x + w / 2, y + h / 2 + size * 0.35, sxCap(key), "sx-chip-t", size, MID);
  };
  const { label } = SX_QUICK_PICK;
  out.push(layer("qlabels", SX_QUICK_TARGETS.map((target) => chip(target)).join("")), see("see-quick", label.x, label.y, label.w, label.h, 7));
  out.push(layer("qpick", outline(SX_QUICK_PICK) + chip(SX_QUICK_PICK, "sx-quick-chip sx-quick-chip-picked")));
  return out.join("");
}

// ---- Music: Free Mode ----
function musicScene(mark) {
  const W = { x: 180, y: 96, w: 920, h: 610 };
  const out = [rect(0, 0, SW, SH, 0, "sx-wall"), menuBar("Music", ["File", "Edit", "Song", "View", "Controls", "Window"], mark), windowShell(W, 200)];
  out.push(text(202, 170, "Library", "sx-t2 sx-b", 12));
  ["Listen Now", "Browse", "Radio"].forEach((name, i) => out.push(sideItem(190, 182 + i * 34, 180, name)));
  out.push(text(202, 312, "Playlists", "sx-t2 sx-b", 12));
  ["Morning Mix", "Focus", "Road Trip"].forEach((name, i) => out.push(sideItem(190, 324 + i * 34, 180, name, i === 0)));
  out.push(rect(410, 128, 150, 150, 10, "sx-art"), text(584, 198, "Morning Mix", "sx-t sx-b", 29), text(584, 226, "Playlist · 6 songs · 22 minutes", "sx-t2", 14));
  const songs = [["First Light", "Aurora Lane", "3:42"], ["Coffee Steam", "The Windowsills", "2:58"], ["Slow Train", "Mara & Co", "4:10"], ["Paper Boats", "Little Harbour", "3:27"], ["Open Road", "Sunday Drivers", "3:51"], ["Blue Hour", "Aurora Lane", "4:05"]];
  out.push(layer("playing", rect(396, 312, 688, 40, 8, "sx-selsoft")));
  songs.forEach(([title, artist, length], i) => {
    const y = 310 + i * 44;
    out.push(line(`M410 ${y}H1070`), text(422, y + 28, String(i + 1), "sx-t2", 13.5, MID), text(452, y + 28, title, "sx-t", 14.5), text(720, y + 28, artist, "sx-t2", 13.5), text(1070, y + 28, length, "sx-t2", 13, END));
  });
  // Transport bar
  out.push(line(`M380 616H${W.x + W.w}`), rect(404, 630, 672, 4, 2, "sx-track"));
  out.push(text(404, 668, "First Light", "sx-t sx-b", 14), text(404, 687, "Aurora Lane", "sx-t2", 12.5));
  out.push(`<circle class="sx-btn" cx="592" cy="666" r="15"/>`, line("M598 659v14l-9-7zM585.5 659h2.6v14h-2.6z", "sx-glyph-fill"));
  out.push(`<circle class="sx-btn" cx="688" cy="666" r="15"/>`, line("M682 659v14l9-7zM691.9 659h2.6v14h-2.6z", "sx-glyph-fill"));
  out.push(`<circle class="sx-play" cx="${SX_PLAY.x}" cy="${SX_PLAY.y}" r="${SX_PLAY.r}"/>`);
  out.push(layer("paused", line(`M${SX_PLAY.x - 5.5} ${SX_PLAY.y - 9}v18l15-9z`, "sx-glyph-on") + text(1076, 672, "0:00 / 3:42", "sx-t2", 13, END)));
  out.push(layer("playing", rect(SX_PLAY.x - 7, SX_PLAY.y - 8.5, 5, 17, 1.2, "sx-glyph-on") + rect(SX_PLAY.x + 2, SX_PLAY.y - 8.5, 5, 17, 1.2, "sx-glyph-on")
    + text(1076, 672, "0:04 / 3:42", "sx-t2", 13, END) + rect(404, 630, 672, 4, 2, "sx-prog")));
  // Arpino
  out.push(layer("dim", dim()), layer("labels", FULL));
  out.push(layer("free", rect(SW - 76, 38, 58, 24, 6, "sx-chip") + text(SW - 47, 55, "FREE", "sx-chip-t", 12.5, MID)));
  // The mark where Free Mode opened: a dot, or an arrow while a direction key is down.
  const origin = (name, cls, symbol) => layer(name, `<g transform="translate(${SX_FREE_START.x} ${SX_FREE_START.y})"><circle class="sx-ret-back" r="7"/><circle class="${cls}" r="7"/><path class="sx-origin-sign" d="${symbol}"/></g>`);
  out.push(origin("origin", "sx-origin", "M0 0h.01"), origin("origin-right", "sx-origin sx-origin-move", "M-3 0H3M.5 -2.5L3 0L.5 2.5"), origin("origin-down", "sx-origin sx-origin-move", "M0 -3V3M-2.5 .5L0 3L2.5 .5"));
  return out.join("");
}

// ---- Tasks: Drag ----
const card = ({ x, y }, title, cls = "sx-card") => rect(x, y, SX_BOARD.w, SX_BOARD.h, 9, cls) + text(x + 14, y + 25, title, "sx-t", 14);
const cardAt = (col, row, title) => card({ x: SX_BOARD.cols[col], y: SX_BOARD.top + row * SX_BOARD.pitch }, title);
// The card while Arpino holds it. The board lifts it a little.
const liftedCard = ({ x, y }) => rect(x - 1, y + 3, SX_BOARD.w + 2, SX_BOARD.h + 3, 11, "sx-shadow") + card({ x, y }, "Book flights", "sx-card sx-card-lift");
// The same card as the pointer carries it, drawn around the pointer's own origin:
// it keeps the spot it was picked up by under the pointer all the way.
const carriedCard = () => layer("carried", liftedCard({ x: SX_DRAG_CARD.x - SX_DRAG_FROM.x, y: SX_DRAG_CARD.y - SX_DRAG_FROM.y }));

function tasksScene(mark) {
  const W = { x: 160, y: 70, w: 960, h: 560 };
  const out = [rect(0, 0, SW, SH, 0, "sx-wall"), menuBar("Tasks", ["File", "Edit", "View", "Board", "Window"], mark), windowShell(W, 180)];
  out.push(text(182, 144, "Boards", "sx-t2 sx-b", 12));
  ["Trip to Lisbon", "Home", "Work"].forEach((name, i) => out.push(sideItem(170, 156 + i * 34, 160, name, i === 0)));
  out.push(text(364, 104, "Trip to Lisbon", "sx-t sx-b", 17), button({ x: 1000, y: 84, w: 96, h: 28 }, "New card", "sx-btn", 13.5), line(`M340 124H${W.x + W.w}`));
  const columns = (counts) => ["To do", "Doing", "Done"].map((name, i) => text(SX_BOARD.cols[i] + 4, 186, name, "sx-t sx-b", 14.5) + text(SX_BOARD.cols[i] + SX_BOARD.w - 4, 186, String(counts[i]), "sx-t2", 13, END)).join("");
  SX_BOARD.cols.forEach((x) => out.push(rect(x - 12, 152, SX_BOARD.w + 24, 420, 14, "sx-stripe")));
  out.push(cardAt(1, 0, "Book hotel"), cardAt(2, 0, "Renew passport"));
  out.push(layer("before", columns([3, 1, 1]) + cardAt(0, 1, "Pack bags") + cardAt(0, 2, "Find a cat sitter")));
  out.push(layer("after", columns([2, 1, 2]) + cardAt(0, 0, "Pack bags") + cardAt(0, 1, "Find a cat sitter")));
  out.push(layer("src", cardAt(0, 0, "Book flights")), layer("lifted", liftedCard(SX_DRAG_CARD)));
  // Once dropped, the board takes the card into the gap.
  out.push(layer("landed", card(SX_DRAG_GAP, "Book flights")));
  // Arpino
  out.push(layer("dim", dim()), layer("labels", FULL));
  out.push(layer("row", rowBand(SX_DRAG_FROM_AT.row)), layer("row2", rowBand(SX_DRAG_TO_AT.row)), layer("fine", fineAt(SX_DRAG_FROM_AT)), layer("fine2", fineAt(SX_DRAG_TO_AT)));
  out.push(see("see-full", ...fullChip(SX_DRAG_FROM_AT)), see("see-row", ...rowChip(SX_DRAG_FROM_AT)), see("see2-full", ...fullChip(SX_DRAG_TO_AT)), see("see2-row", ...rowChip(SX_DRAG_TO_AT)));
  return out.join("");
}

const SCENES = { grid: mailScene, quick: filesScene, free: musicScene, drag: tasksScene, undo: (mark) => mailScene(mark, true), aim: posterScene };
// The frame each example arrives on: after the opening tap, so the overlay is
// on screen before any script runs.
const FIRST = 1;

// Everything an example can show, one hidden layer per state.
export const sceneBody = (id, mark) => SCENES[id](mark) + pointer(SX_DEMOS[id].frames[FIRST].ptr, id === "drag" ? carriedCard() : "");

// The scene is one group with an id, so the close-up under the picture can show
// part of it again with <use>, kept in step with no second drawing.
export function sceneSvg(id, mark) {
  const demo = SX_DEMOS[id];
  const first = demo.frames[FIRST];
  const lit = sceneBody(id, mark).replace(/class="sx-l" data-l="([^"]+)"/g, (all, name) => (first.show.includes(name) ? `class="sx-l on" data-l="${name}"` : all));
  return `<svg class="sx-svg" viewBox="0 0 ${SW} ${SH}" role="img" aria-label="${esc(demo.alt)}"><g id="sx-scene-${id}">${lit}</g></svg>`;
}

// Each key of an example is a button. Its name says the key, how to press it
// when the cap prints "hold" or "tap", what it does and where it is in the example
// ("D, hold to move right, key 3 of 6"); the current one is
// aria-current="step". Pressing or clicking one shows the screen after it.
const HOW = new Set(["hold", "tap"]);
export const keyDoes = (key) => (HOW.has(key.how) ? `${key.how} to ${key.does}` : key.does);
export const keyName = (key, i, count) => `${key.name || key.cap}, ${keyDoes(key)}, key ${i + 1} of ${count}`;
const keyStrip = (id, index) => {
  const demo = SX_DEMOS[id];
  const buttons = demo.keys.map((key, i) =>
    `<button type="button" class="sx-key" data-sx-key="${i}" data-state="${i < FIRST ? "done" : i === FIRST ? "now" : "next"}"${i === FIRST ? ' aria-current="step"' : ""} aria-label="${esc(keyName(key, i, demo.keys.length))}"><b>${esc(key.cap)}</b>${key.how ? `<i>${key.how}</i>` : ""}</button>`).join('<span class="sx-then" aria-hidden="true">›</span>');
  return `<div class="sx-keys" role="group" aria-label="Keys of the ${esc(demo.tab)} example" data-sx-strip="${id}"${index ? " hidden" : ""}>${buttons}</div>`;
};

const demoHtml = (id, index, mark) => `<div class="sx-demo" data-sx-demo="${id}"${index ? " hidden" : ""}><div class="sx-screen">${sceneSvg(id, mark)}</div></div>`;

// The numbered steps. The title of each is a button that shows where that step
// starts; the card around it is its click target.
function stepsHtml(id, index) {
  const demo = SX_DEMOS[id];
  const current = demo.keys[FIRST].step;
  const state = (step) => (step === current ? ' data-state="current" aria-current="step"' : step < current ? ' data-state="done"' : "");
  return `<ol class="sx-steps" data-sx-steps="${id}" aria-label="Steps of the ${esc(demo.tab)} example"${index ? " hidden" : ""}>${demo.steps.map((step, i) => `<li data-sx-step="${i + 1}"${state(i + 1)}><button type="button" data-sx-step-go="${i + 1}">${esc(step.title)}</button><span>${esc(step.text)}</span></li>`).join("")}</ol>`;
}

// Three places on the page show words that change with every key: the caption,
// the status line and the line under the keyboard. Each keeps the room of the
// longest words it can show, so nothing on the page ever moves (`data-longest`).
const NO_STATUS = "The overlay is closed.";
const RETURN_HINT = " You can also press Return.";
const everyDemo = Object.values(SX_DEMOS);
const everyFrame = everyDemo.flatMap((demo) => demo.frames);
const LONGEST_STATUS = longest(everyFrame.flatMap((frame) => [frame.status, frame.waiting ? frame.waiting.status : ""]));
const LONGEST_CAPTION = longest([
  ...everyFrame.map((frame) => frame.say),
  ...everyDemo.map((demo) => `${demo.frames.at(-1).say} ${PLAYER_DONE}${RETURN_HINT}`),
  ...everyDemo.flatMap((demo) => Object.entries(demo.also).flatMap(([frame, answers]) => Object.values(answers).map((would) => playerAside(demo.keys[frame], would)))),
]);
const LONGEST_LEGEND = "Next key: Return, in keyboard practice, marked “Enter” on this keyboard.";

// `keyboard` is the keyboard drawing from build.mjs. It is the keyboard
// practice surface: keys typed reach the examples only while it has focus,
// which a person gives it on purpose (Practice with my keyboard, or a click on
// the drawing). Its yellow key is the next to press and its caps go down with
// every key, whoever presses it.
export function screensHtml({ mark, keyboard }) {
  const first = SX_DEMOS[SX_DEMO_ORDER[0]];
  const shot = first.frames[FIRST];
  const tabs = SX_DEMO_ORDER.map((id, i) => `<button type="button" data-sx-tab="${i}"${i === 0 ? ' aria-current="true"' : ""}><b>${esc(SX_DEMOS[id].tab)}</b><span>${esc(SX_DEMOS[id].sub)}</span></button>`).join("");
  return `<section class="sx" data-sx aria-labelledby="sx-h">
<h2 id="sx-h">How it works</h2>
<p class="sx-lede">Tap the yellow keys below the picture. Try <b>Grid</b> to click Reply or <b>Fine aim</b> to change the sky in a poster.</p>
<p class="sx-before">This is a browser simulation of Arpino 1.0 for Mac. It uses the default US keys with Pointer Actions on. If Arpino is running, choose <b>Pause Arpino</b> before you select <b>Practice with my keyboard</b>.</p>
<noscript><p class="sx-before">These examples need JavaScript. Without it, you see one step of the first one.</p></noscript>
${sharedDefs()}
<div class="sx-tabs" role="group" aria-label="Examples">${tabs}</div>
<div class="sx-body">
<div class="sx-main">
<div class="sx-demos">${SX_DEMO_ORDER.map((id, i) => demoHtml(id, i, mark)).join("\n")}</div>
<div class="sx-detail">
<div class="sx-seen">
<div class="sx-zoom" data-sx-zoom aria-hidden="true"><p class="sx-label">Close-up</p><div class="sx-zoomframe"><svg class="sx-zoomsvg" viewBox="${shot.zoom.join(" ")}" focusable="false"><use href="#sx-scene-${SX_DEMO_ORDER[0]}"/></svg></div></div>
<p class="sx-status" data-sx-status><b class="sx-label">Arpino’s status line</b> <span class="kx-words" data-longest="${esc(LONGEST_STATUS)}"><span data-sx-status-text>${esc(shot.status)}</span></span></p>
</div>
<div class="sx-cap">
<div class="kx-words sx-saying" data-longest="${esc(LONGEST_CAPTION)}"><p class="sx-say" id="sx-say" data-sx-say data-kind="say">${esc(shot.say)}</p></div>
<div class="sx-strips">${SX_DEMO_ORDER.map(keyStrip).join("")}</div>
<div class="sx-ctl" role="group" aria-label="Playback"><button type="button" data-sx-act="play">Play</button><button type="button" data-sx-act="back" aria-label="Back one key">‹ Back</button><button type="button" data-sx-act="next" aria-label="Next key">Next ›</button><button type="button" data-sx-act="next-demo">Next example</button></div>
<p class="sx-practice"><button type="button" data-sx-act="practice">Practice with my keyboard</button><span>On a layout other than US, press the key in the place of the yellow one. <b class="sx-practice-on">Keyboard practice is on. Tab leaves it.</b></span></p>
</div>
</div>
</div>
<div class="sx-side">
<div class="sx-stepstack">${SX_DEMO_ORDER.map(stepsHtml).join("")}</div>
<div class="sx-kb"><div class="iso-stage" data-kb-stage tabindex="0" role="group" aria-label="Keyboard practice. Press the next key or use the buttons below the picture. Tab leaves keyboard practice." aria-describedby="sx-say">${keyboard}</div>
<p class="kx-words sx-kblegend" data-longest="${esc(LONGEST_LEGEND)}"><span data-sx-kblegend>Next key: W.</span></p>
<p class="sx-kbnote"><b>Delete</b> steps back in the grid. <b>Esc</b> closes the overlay. During a drag, Esc asks Arpino to let go at the pointer. Esc does not undo the drag. <a href="#kx-release" data-sx-jump>Check that the item is free</a>.</p><p class="sx-kbnote">In keyboard practice, <b>Return</b> can replace the opening tap. Keys <b>1</b> to <b>${SX_DEMO_ORDER.length}</b> choose an example. Follow the highlighted key to continue. Arpino may respond differently to other keys.</p>
<p class="sx-kbnote">The keyboard is a Merisi Sessanta. Switch the page theme to see its other layout.</p></div>
</div>
</div>
<p class="sx-vh" data-sx-live role="status" aria-live="polite" aria-atomic="true"></p>
<p class="sx-note">These drawings simplify Arpino’s overlay and shorten its messages. The yellow ring shows where to look.</p>
</section>`;
}

// The colors of the drawn screens in each theme. The light theme changes only
// what differs. The README pictures (pictures.mjs) use the same values.
export const themeVars = {
  dark: "--sx-wall-a:#2b3550;--sx-wall-b:#141826;--sx-win:#1e2024;--sx-side:#27292e;--sx-line:rgba(255,255,255,.1);--sx-ink:#ecedef;--sx-ink2:#9da0a8;--sx-ctl:#35383e;--sx-soft:rgba(255,255,255,.09);--sx-stripe:rgba(255,255,255,.035);--sx-card:#2c2f35;--sx-menubar:rgba(22,24,31,.86);--sx-accent:#1b5fc4;--sx-key:#ffd84d;--sx-key-ink:#1b1a14",
  light: "--sx-wall-a:#b7cbe9;--sx-wall-b:#ead9e4;--sx-win:#ffffff;--sx-side:#eef0f3;--sx-line:rgba(0,0,0,.11);--sx-ink:#1d1d1f;--sx-ink2:#5f6168;--sx-ctl:#e7e8eb;--sx-soft:rgba(0,0,0,.07);--sx-stripe:rgba(0,0,0,.035);--sx-card:#ffffff;--sx-menubar:rgba(255,255,255,.78);--sx-key:#ffc21a",
};

// The rules that color a scene. They hold no layout and no motion, so the
// README pictures can use them as they are.
export const paintCss = `.sx-print-paper{fill:#faf5e9}
.sx-wall{fill:url(#sx-wall)}
.sx-menubar{fill:var(--sx-menubar)}
.sx-menumark{color:var(--sx-ink)}
.sx-shadow{fill:#000;opacity:.3}
.sx-shadow-far{opacity:.12}
.sx-win{fill:var(--sx-win);stroke:var(--sx-line)}
.sx-side{fill:var(--sx-side)}
.sx-rule{fill:none;stroke:var(--sx-line)}
.sx-ico{fill:var(--sx-accent);opacity:.75}
.sx-t{fill:var(--sx-ink)}
.sx-t2{fill:var(--sx-ink2)}
.sx-t-on,.sx-t2-on{fill:#fff}
.sx-t2-on{opacity:.9}
.sx-b{font-weight:650}
.sx-sel,.sx-btn-on,.sx-avatar,.sx-play{fill:var(--sx-accent)}
.sx-selsoft{fill:var(--sx-soft)}
.sx-stripe{fill:var(--sx-stripe)}
.sx-btn{fill:var(--sx-ctl);stroke:var(--sx-line)}
.sx-card{fill:var(--sx-card);stroke:var(--sx-line)}
.sx-card-lift{stroke:var(--sx-accent);stroke-width:1.6}
.sx-field{fill:var(--sx-stripe);stroke:var(--sx-line)}
.sx-glyph{fill:none;stroke:var(--sx-ink);stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
.sx-glyph-fill{fill:var(--sx-ink)}
.sx-glyph-on{fill:#fff}
.sx-art{fill:url(#sx-art)}
.sx-track{fill:var(--sx-soft)}
.sx-prog{fill:var(--sx-accent);transform-box:fill-box;transform-origin:left center;transform:scaleX(.02)}
.sx-caret{fill:var(--sx-accent)}
/* Arpino's own drawing keeps the overlay's configured colors in both themes:
   tint #08111A, grid lines #64748B at 60%, selected row #22D3EE, fine grid #94A3B8 at 50%, found #34D399. */
.sx-tint{fill:#08111a;opacity:.6}
.sx-gridline{fill:none;stroke:#64748b;stroke-opacity:.6}
.sx-glow{fill:none;stroke:url(#sx-glow);stroke-width:5}
.sx-glow-wide{stroke-width:16;opacity:.22}
.sx-chip{fill:#020617;fill-opacity:.85}
.sx-quick-chip{fill:#020617;stroke:#f8fafc;stroke-opacity:.5;stroke-width:1}
.sx-quick-chip-picked{fill:#1b3949;stroke-opacity:.9;stroke-width:2}
.sx-chip-t,.sx-fine-t{fill:#f8fafc;font-weight:700}
.sx-rowband{fill:#0b1020;fill-opacity:.72;stroke:#22d3ee;stroke-width:1.5}
.sx-fineback{fill:#0b1020;fill-opacity:.55;stroke:#94a3b8;stroke-opacity:.5;stroke-width:.8}
.sx-found{fill:none;stroke:#34d399;stroke-width:2.2}
.sx-found-back{fill:none;stroke:#020617;stroke-opacity:.9;stroke-width:5.4}
.sx-see{fill:none;stroke:var(--sx-key);stroke-width:2.6;vector-effect:non-scaling-stroke}
.sx-see-back{fill:none;stroke:#1b1a14;stroke-opacity:.9;stroke-width:5.6;vector-effect:non-scaling-stroke}
.sx-ret{fill:none;stroke:#f8fafc;stroke-width:2;stroke-linecap:round}
.sx-ret-back{fill:none;stroke:#020617;stroke-width:4;stroke-linecap:round}
.sx-origin{fill:#020617;stroke:#f8fafc;stroke-width:2}
.sx-origin-move{stroke:#22d3ee}
.sx-origin-sign{fill:none;stroke:#f8fafc;stroke-width:1.5;stroke-linecap:round;stroke-linejoin:round}
.sx-arrow{fill:#fff;stroke:#111;stroke-width:1.3;stroke-linejoin:round}`;

export const screensCss = `
.sx{margin-top:10px;${themeVars.dark}}
body[data-theme="light"] .sx{${themeVars.light}}
.sx h2{margin:0 0 6px;color:var(--anatomy-strong);font-size:22px;letter-spacing:-.005em}
.sx-lede{margin:0 0 4px;color:var(--anatomy-text);font-size:16.5px;line-height:1.5}
.sx-before{margin:0 0 12px;max-width:96ch;color:var(--anatomy-text);font-size:14.5px;line-height:1.45}
.sx-lede b,.sx-before b{color:var(--anatomy-strong)}
.sx-defs{position:absolute}
.sx-vh{position:absolute;width:1px;height:1px;margin:0;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
.sx-tabs{display:grid;grid-template-columns:repeat(${SX_DEMO_ORDER.length},minmax(0,1fr));gap:6px;margin:0 0 12px;max-width:1128px}
.sx-tabs button{display:grid;gap:1px;text-align:left;padding:7px 12px;line-height:1.25;border-color:var(--anatomy-lo);min-height:50px;align-content:center}
.sx-tabs button b{font-size:15px;font-weight:650;color:var(--anatomy-text)}
.sx-tabs button span{font-size:13px;color:var(--anatomy-text)}
.sx-tabs button[aria-current="true"]{border-color:var(--anatomy-strong);box-shadow:inset 0 -3px 0 var(--anatomy-strong)}
.sx-tabs button[aria-current="true"] b{color:var(--anatomy-strong)}
.sx-body{display:grid;gap:14px}
.sx-main{min-width:0;container-type:inline-size}
/* The examples share one cell, and so do their step lists and key rows, so switching between them never moves the page. */
.sx-demos,.sx-stepstack,.sx-strips{display:grid;min-width:0}
.sx-demo,.sx-steps,.sx-keys{grid-area:1 / 1;min-width:0}
.sx-demo[hidden],.sx-keys[hidden]{display:block;visibility:hidden}
.sx-keys[hidden]{display:flex}
.sx-steps[hidden]{display:grid;visibility:hidden}
.sx-screen{position:relative;padding:9px;border-radius:16px;background:#050506;box-shadow:0 0 0 1px var(--anatomy-lo),0 18px 40px rgba(0,0,0,.28)}
.sx-svg{display:block;width:100%;height:auto;aspect-ratio:${SW} / ${SH};border-radius:8px;overflow:hidden;font-family:ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
.sx-l{opacity:0;transition:opacity .16s ease}
.sx-l.on{opacity:1}
${paintCss}
/* A completed refinement must never leave two partly visible proposals. */
[data-sx-demo="aim"] .sx-l{transition:none}
.sx-ptr{transition:transform .45s var(--anatomy-ease)}
/* The drop: the card rides with the pointer, then the board takes it into the gap. */
@keyframes sx-carry{0%,82%{opacity:1}100%{opacity:0}}
@keyframes sx-land{0%,82%{opacity:0}100%{opacity:1}}
.sx-l.on[data-l="carried"]{animation:sx-carry 1.15s linear both}
.sx-l.on[data-l="landed"]{animation:sx-land 1.15s linear both}
[data-jump] .sx-l.on[data-l="carried"]{animation:none;opacity:0}
[data-jump] .sx-l.on[data-l="landed"]{animation:none}
@keyframes sx-prog{from{transform:scaleX(0)}to{transform:scaleX(.02)}}
.sx-l.on .sx-prog{animation:sx-prog 1.2s ease-out both}
/* The ring and the caret move only while the examples play on screen. */
@keyframes sx-blink{50%{opacity:0}}
.sx[data-anim] .sx-l.on .sx-caret{animation:sx-blink 1s steps(1) infinite}
@keyframes sx-see{0%,100%{stroke-opacity:1}50%{stroke-opacity:.6}}
.sx[data-anim] .sx-l.on .sx-see{animation:sx-see 1.3s ease-in-out infinite}
/* Under the picture: what Arpino shows (a close-up of the part that matters, and the status line), then what to do. */
.sx-detail{display:grid;gap:12px;margin-top:12px;align-items:start;grid-template-columns:minmax(0,1fr)}
.sx-seen{display:flex;flex-wrap:wrap;gap:12px;min-width:0}
.sx-zoom{flex:0 1 360px;min-width:0}
.sx-label{display:block;margin:0 0 4px;color:var(--anatomy-text);font:600 11px/1.5 var(--anatomy-mono);letter-spacing:.06em;text-transform:uppercase}
.sx-zoomframe{padding:5px;border-radius:12px;background:#050506;box-shadow:0 0 0 1px var(--anatomy-lo)}
.sx-zoomsvg{display:block;width:100%;height:auto;aspect-ratio:2 / 1;border-radius:8px;font-family:ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
.sx-cap{display:grid;gap:10px;min-width:0}
.sx-status{flex:1 1 220px;margin:0;font-size:14px;line-height:1.45}
.sx-status .kx-words{place-items:start}
.sx-status .kx-words>*,.sx-status .kx-words::after{padding:2px 8px;font-weight:600}
[data-sx-status-text]{border-radius:6px;background:#020617;color:#f8fafc;box-shadow:0 0 0 1px var(--anatomy-lo)}
.sx-status[data-empty] [data-sx-status-text]{padding-inline:0;background:none;box-shadow:none;color:var(--anatomy-text);font-weight:400}
.sx-keys{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
.sx-key{display:inline-grid;justify-items:center;align-content:center;min-width:44px;min-height:44px;box-sizing:border-box;padding:3px 10px;border:1px solid var(--anatomy-mid);border-bottom-width:3px;border-radius:8px;background:var(--anatomy-paper);color:var(--anatomy-strong);transition:background .15s ease,color .15s ease,border-color .15s ease}
.sx-key b{font:650 15px/1.2 ui-sans-serif,system-ui,-apple-system,sans-serif;white-space:nowrap}
.sx-key i{font:11px/1.1 var(--anatomy-mono);font-style:normal}
/* Done keys are solid, keys still to come are dashed, and the next key has a ring as well as its color. */
.sx-key[data-state="next"]{border-style:dashed;border-bottom-style:solid}
.sx-key[data-state="done"]{border-color:var(--anatomy-hi)}
.sx-key[data-state="now"],.sx-key[data-state="now"]:hover{background:var(--sx-key);border-color:var(--sx-key);color:var(--sx-key-ink);border-bottom-color:rgba(0,0,0,.45);box-shadow:0 0 0 2px var(--anatomy-page),0 0 0 4px var(--anatomy-strong)}
.sx-key:active{transform:translateY(2px);border-bottom-width:1px}
.sx-then{color:var(--anatomy-text)}
.sx-saying{font-size:18px;line-height:1.45;max-width:64ch}
.sx-say{margin:0;color:var(--anatomy-strong)}
.sx-say[data-kind="warn"]{color:var(--anatomy-text)}
@keyframes sx-nudge{0%,100%{transform:translateX(0)}25%{transform:translateX(-4px)}75%{transform:translateX(4px)}}
.sx-say[data-nudge]{animation:sx-nudge .22s ease}
.sx-ctl{display:flex;flex-wrap:wrap;gap:8px}
.sx-ctl button,.sx-practice button{min-height:44px;font-size:14px}
.sx-ctl [data-sx-act="play"]{min-width:76px}
.sx-ctl [aria-disabled="true"]{opacity:.5;cursor:default}
.sx-ctl [data-sx-act="next-demo"][data-done]{background:var(--sx-key);border-color:var(--sx-key);color:var(--sx-key-ink)}
.sx-practice{margin:0;display:flex;flex-wrap:wrap;align-items:start;gap:6px 12px;color:var(--anatomy-text);font-size:14px;line-height:1.45}
.sx-practice span{flex:1 1 240px}
.sx-practice-on{display:block;visibility:hidden;color:var(--anatomy-strong);font-weight:600}
.sx:has([data-kb-stage]:focus) .sx-practice-on{visibility:visible}
.sx-side{display:grid;gap:14px;align-content:start;min-width:0}
.sx-steps{list-style:none;margin:0;padding:0;display:grid;gap:8px;counter-reset:sx;align-content:start}
.sx-steps li{counter-increment:sx;position:relative;display:grid;gap:2px;padding:10px 14px 10px 50px;border:1px solid var(--anatomy-lo);border-radius:10px;background:var(--anatomy-card);transition:border-color .15s ease}
.sx-steps li::before{content:counter(sx);position:absolute;left:13px;top:11px;width:26px;height:26px;border-radius:50%;display:grid;place-items:center;border:1px solid var(--anatomy-mid);color:var(--anatomy-text);font:650 14px/1 ui-sans-serif,system-ui,-apple-system,sans-serif}
.sx-steps li button{display:block;margin:0;padding:0;min-height:0;border:0;border-radius:0;background:none;text-align:left;color:var(--anatomy-strong);font-size:16px;line-height:1.3;font-weight:650;cursor:pointer}
.sx-steps li button::after{content:"";position:absolute;inset:0;border-radius:10px}
.sx-steps li button:focus-visible{outline:none}
.sx-steps li button:focus-visible::after{outline:2px solid var(--anatomy-strong);outline-offset:2px}
.sx-steps li span{color:var(--anatomy-text);font-size:14.5px;line-height:1.4}
.sx-steps li[data-state="current"]{border-color:var(--anatomy-strong);box-shadow:inset 3px 0 0 var(--anatomy-strong)}
.sx-steps li[data-state="current"]::before{background:var(--sx-key);border-color:var(--sx-key);color:var(--sx-key-ink)}
.sx-steps li[data-state="done"]::before{content:"✓";color:var(--anatomy-strong);border-color:var(--anatomy-hi)}
.sx-kb .iso-stage{border-radius:10px}
.sx-kb .iso-svg{display:block;width:100%;height:auto}
.sx-kblegend{margin:2px 0 0;color:var(--anatomy-strong);font-size:15px;font-weight:600;line-height:1.45}
.sx-kbnote{margin:2px 0 0;color:var(--anatomy-text);font-size:13.5px;line-height:1.45}
.sx-kbnote b{color:var(--anatomy-strong)}
.sx-kbnote a{color:var(--anatomy-strong)}
.sx-note{margin:16px 0 0;max-width:86ch;color:var(--anatomy-text);font-size:13.5px}
/* The close-up sits beside the words only when the column is wide enough to
   keep its letters readable; otherwise it goes above them. */
@container (min-width:700px){
  .sx-detail{grid-template-columns:330px minmax(0,1fr)}
}
@media (min-width:900px){
  .sx-body{grid-template-columns:minmax(0,1fr) clamp(320px,32vw,440px);gap:20px;align-items:start}
  /* Scroll a little and the steps and the keyboard stay where they are. */
  .sx-side{position:sticky;top:10px}
}
@media (max-width:899px){
  .sx-lede{font-size:16px}
  .sx-tabs{grid-template-columns:repeat(3,minmax(0,1fr))}
  .sx-tabs button{padding:6px 8px;min-height:46px}
  .sx-tabs button b{font-size:14px}
  .sx-tabs button span{font-size:12px}
  .sx-screen{padding:5px;border-radius:11px}
  .sx-svg{border-radius:6px}
  .sx-saying{font-size:16px}
}
/* On a phone show only the names and keep the same touch targets. */
@media (max-width:640px){
  .sx-tabs{display:flex;flex-wrap:wrap;gap:5px}
  .sx-tabs button{min-height:44px;padding:4px 10px}
  .sx-tabs button span{display:none}
}
@media (max-width:480px){
  .sx-tabs{display:grid}
  .sx-tabs button{text-align:center;padding-inline:4px}
}
@media (prefers-reduced-motion:reduce){
  .sx-l,.sx-ptr,.sx-key,.sx-steps li{transition:none!important}
  .sx-say[data-nudge],.sx-l.on .sx-prog,.sx .sx-l.on .sx-caret,.sx .sx-l.on .sx-see,.sx-l.on[data-l="landed"]{animation:none!important}
  .sx-l.on[data-l="carried"]{animation:none;opacity:0}
  .sx-key:active{transform:none}
}
/* High contrast takes the colors and the rings away, so the key, the step and the example that count get an outline. */
@media (forced-colors:active){
  .sx-key[data-state="now"],.sx-steps li[data-state="current"],.sx-tabs button[aria-current="true"]{outline:3px solid Highlight;outline-offset:1px}
}
`;

// What the page script needs at run time: keys, frames and words, no drawing.
export const screensData = () => SX_DEMO_ORDER.map((id) => {
  const demo = SX_DEMOS[id];
  return {
    id,
    tab: demo.tab,
    steps: demo.steps.length,
    held: demo.held || null,
    also: demo.also || null,
    keep: demo.keep || null,
    ...(demo.steer !== undefined ? { steer: demo.steer } : {}),
    keepNote: demo.keepNote || null,
    keys: demo.keys.map(({ how, does, ...key }) => key),
    frames: demo.frames.map((frame) => ({ show: frame.show, ptr: frame.ptr, glide: frame.glide || 0, line: id === "free", dwell: frame.dwell, say: frame.say, status: frame.status, zoom: frame.zoom, waiting: frame.waiting })),
  };
});

// The page's script. It draws nothing: it shows the frame the player is on,
// moves the caps of the drawn keyboard, and turns keys and clicks into player
// steps. layout.mjs and player.mjs are inlined ahead of it.
export const screensLive = ({ demos, down }) => `
const DOWN = ${JSON.stringify(down)};
const SX = ${JSON.stringify(demos)};
const body = document.body;
const sxRoot = document.querySelector("[data-sx]");
const stage = sxRoot.querySelector("[data-kb-stage]");
const svg = stage.querySelector("svg");
const themeBtn = document.querySelector("[data-theme-toggle]");
const sxPanels = [...sxRoot.querySelectorAll("[data-sx-demo]")];
const sxLists = [...sxRoot.querySelectorAll("[data-sx-steps]")];
const sxStrips = [...sxRoot.querySelectorAll("[data-sx-strip]")];
const sxTabs = [...sxRoot.querySelectorAll("[data-sx-tab]")];
const sayEl = sxRoot.querySelector("[data-sx-say]");
const NO_STATUS = ${JSON.stringify(NO_STATUS)}, RETURN_HINT = ${JSON.stringify(RETURN_HINT)};
const statusEl = sxRoot.querySelector("[data-sx-status]");
const statusText = statusEl.querySelector("[data-sx-status-text]");
const liveEl = sxRoot.querySelector("[data-sx-live]");
const zoomSvg = sxRoot.querySelector("[data-sx-zoom] svg");
const zoomUse = zoomSvg.querySelector("use");
const legendEl = sxRoot.querySelector("[data-sx-kblegend]");
const ctl = (name) => sxRoot.querySelector('[data-sx-act="' + name + '"]');
const playBtn = ctl("play"), backBtn = ctl("back"), nextBtn = ctl("next"), nextDemoBtn = ctl("next-demo");
const still = matchMedia("(prefers-reduced-motion: reduce)");

// ---- The drawn keyboard ----
// Caps by board and by the DOM key code they stand for.
const boardEls = { wk: new Map(), hhkb: new Map() };
for (const el of svg.querySelectorAll("[data-board] [data-key]")) boardEls[el.closest("[data-board]").dataset.board].set(el.dataset.key, el);
const boardId = () => layoutForTheme(body.dataset.theme);
const keyEls = () => boardEls[boardId()];
const capOn = (code) => (code ? capFor(boardId(), code) : null);
// Each exposed stem is the same prism used in the audit. Only its top
// retracts; the rigid cap above it moves as a whole along DOWN.
const switchPaths = { wk: new Map(), hhkb: new Map() };
for (const el of svg.querySelectorAll("[data-switch]")) {
  const paths = [...el.querySelectorAll("path")].map((path) => ({ path, rest: path.dataset.rest, from: path.dataset.rest.match(/-?[0-9]*[.]?[0-9]+/g).map(Number), to: path.dataset.full.split(",").map(Number) }));
  switchPaths[el.closest("[data-board]").dataset.board].set(el.dataset.switch, paths);
}
function moveSwitch(board, code, amount) {
  for (const p of switchPaths[board].get(code) || []) {
    let i = 0;
    p.path.setAttribute("d", amount ? p.rest.replace(/-?[0-9]*[.]?[0-9]+/g, () => { const n = p.from[i] + (p.to[i] - p.from[i]) * amount; i++; return n.toFixed(2); }) : p.rest);
  }
}
let held = { space: false };
// Caps held down by real keys, keyed by cap code on the active board.
const physical = new Set();
const keyAnim = new Map();
let frame = 0, previous = 0, visible = false;
// A short press for clicks and for the playback; real keys hold instead.
function press(code, seconds) {
  if (!code || !keyEls().has(code)) return;
  const s = keyAnim.get(code) || { at: 0, held: 0 };
  s.held = seconds || (still.matches ? 0.22 : 0.14);
  keyAnim.set(code, s);
  run();
}
function hold(code) { if (!keyEls().has(code)) return; physical.add(code); const s = keyAnim.get(code) || { at: 0, held: 0 }; keyAnim.set(code, s); run(); }
function release(code) { physical.delete(code); run(); }
function releaseAll() {
  physical.clear();
  held.space = false;
  spaceTap = null;
  soleTap = null;
  for (const [board, map] of Object.entries(boardEls)) for (const [code, el] of map) { el.removeAttribute("transform"); el.removeAttribute("data-down"); moveSwitch(board, code, 0); }
  keyAnim.clear();
}
function resetDocumentInput() {
  releaseAll();
  keysDown.clear();
  pointersDown.clear();
}
const ease = (current, target, dt, tau) => current + (target - current) * (1 - Math.exp(-dt / tau));
// Frames are requested only while a cap is still traveling. A cap held down
// by a real key settles and waits for its key-up, which starts them again.
function tick(now) {
  const dt = previous ? Math.min((now - previous) / 1000, 1 / 30) : 1 / 60;
  previous = now;
  const calm = still.matches;
  const map = keyEls();
  let moving = false;
  for (const [code, s] of keyAnim) {
    s.held = Math.max(0, s.held - dt);
    const want = s.held > 0 || physical.has(code) ? 1 : 0;
    s.at = calm ? want : ease(s.at, want, dt, want ? 0.025 : 0.07);
    if (Math.abs(want - s.at) < 0.01) s.at = want;
    const el = map.get(code);
    if (!el) { keyAnim.delete(code); continue; }
    if (s.at) el.setAttribute("transform", "translate(" + (DOWN[0] * s.at).toFixed(2) + " " + (DOWN[1] * s.at).toFixed(2) + ")"); else el.removeAttribute("transform");
    el.toggleAttribute("data-down", s.at > 0.5);
    moveSwitch(boardId(), code, s.at);
    if (s.held > 0 || s.at !== want) moving = true;
    if (!want && !s.at) keyAnim.delete(code);
  }
  frame = visible && moving && !document.hidden ? requestAnimationFrame(tick) : 0;
}
function run() { if (!frame && visible && !document.hidden) { previous = 0; frame = requestAnimationFrame(tick); } }

// ---- The examples ----
// They play by themselves only while on screen and motion is allowed, and stop
// for good when a person picks an example, moves into its controls, or starts
// keyboard practice. Play starts them again from where they are.
let state = playerStart(!still.matches);
let sxTimer = 0, sxWas = "", previewTimer = 0;
const practicing = () => document.activeElement === stage;
// The Mac name of a key, and what the drawn board prints on it when that differs.
const MAC_NAME = { space: "Space", delete: "Delete", escape: "Esc" };
function legendFor(want, lit) {
  if (!lit) return "";
  const name = want ? (want.act === "open" ? want.name : want.act === "key" ? (want.key === ";" ? "Semicolon (;)" : want.cap) : MAC_NAME[want.act]) : "Return, in keyboard practice";
  const cap = capsOf(boardId()).find((c) => c.code === lit);
  const printed = cap ? cap.legend : "";
  const same = !printed || printed === name || printed === (want && want.cap) || (want && want.key === ";" && printed === ";");
  return "Next key: " + name + (same ? "" : ", marked “" + printed + "” on this keyboard") + ".";
}
function syncMotion() {
  // The yellow ring and the caret move only while the examples play on screen.
  sxRoot.toggleAttribute("data-anim", state.playing && visible && !document.hidden && !still.matches);
}
function render(announce) {
  const demo = SX[state.demo];
  const shot = demo.frames[state.frame];
  const last = state.frame === demo.frames.length - 1;
  sxTabs.forEach((tab, i) => { if (i === state.demo) tab.setAttribute("aria-current", "true"); else tab.removeAttribute("aria-current"); });
  sxPanels.forEach((panel, i) => { panel.hidden = i !== state.demo; });
  sxLists.forEach((list, i) => { list.hidden = i !== state.demo; });
  sxStrips.forEach((strip, i) => { strip.hidden = i !== state.demo; });
  const panel = sxPanels[state.demo];
  // The illustrated lookup only changes the drawing. The next key works
  // immediately. Leaving this frame cancels its pending outline.
  clearTimeout(previewTimer);
  const overlay = (view) => {
    for (const el of panel.querySelectorAll("[data-l]")) el.classList.toggle("on", view.show.includes(el.dataset.l));
    statusText.textContent = view.status || NO_STATUS;
    statusEl.toggleAttribute("data-empty", !view.status);
  };
  // The pointer travels only from the frame before. A jump puts it in place at once,
  // so a carried card never flies in from somewhere it was not.
  const here = state.demo + ":" + state.frame;
  if (shot.waiting && sxWas !== here && !still.matches) {
    overlay(shot.waiting);
    previewTimer = setTimeout(() => overlay(shot), shot.waiting.ms);
  } else overlay(shot);
  const stepped = sxWas === here || sxWas === state.demo + ":" + (state.frame - 1) || state.rest !== null;
  sxWas = here;
  panel.toggleAttribute("data-jump", !stepped);
  const ptr = panel.querySelector("[data-sx-ptr]");
  ptr.style.transitionDuration = !stepped ? "0s" : shot.glide ? shot.glide + "ms" : "";
  ptr.style.transitionTimingFunction = shot.glide && shot.line ? "linear" : "";
  // After Esc lets go of a held item, the pointer rests where it let go.
  const at = state.rest === null ? shot.ptr : demo.frames[state.rest].ptr;
  ptr.style.transform = "translate(" + at[0] + "px," + at[1] + "px)";
  // The close-up shows the same scene again, at the part that matters now.
  if (zoomUse.getAttribute("href") !== "#sx-scene-" + demo.id) zoomUse.setAttribute("href", "#sx-scene-" + demo.id);
  // After Esc in Free Mode it stays on the pointer where the reader left it;
  // after Esc in a drag it shows the card it let go of (frame 0's close-up).
  const zoom = state.rest !== null && !demo.held ? demo.frames[state.rest].zoom : shot.zoom;
  zoomSvg.setAttribute("viewBox", zoom.join(" "));
  const strip = sxStrips[state.demo];
  for (const key of strip.querySelectorAll("[data-sx-key]")) {
    const i = Number(key.dataset.sxKey);
    key.dataset.state = i < state.frame ? "done" : i === state.frame ? "now" : "next";
    if (i === state.frame) key.setAttribute("aria-current", "step"); else key.removeAttribute("aria-current");
  }
  const current = playerStep(SX, state);
  for (const step of sxLists[state.demo].querySelectorAll("[data-sx-step]")) {
    const i = Number(step.dataset.sxStep);
    if (i === current) step.dataset.state = "current"; else if (i < current) step.dataset.state = "done"; else delete step.dataset.state;
    if (i === current) step.setAttribute("aria-current", "step"); else step.removeAttribute("aria-current");
  }
  const complete = last && !state.playing;
  const done = complete ? " " + PLAYER_DONE + (practicing() ? RETURN_HINT : "") : "";
  const text = state.note ? state.note.text + (state.note.text === PLAYER_DONE && practicing() ? RETURN_HINT : "") : shot.say + done;
  sayEl.dataset.kind = state.note ? state.note.kind : "say";
  if (sayEl.textContent !== text) sayEl.textContent = text;
  if (announce && state.note && state.note.kind === "warn" && !still.matches) { sayEl.removeAttribute("data-nudge"); void sayEl.offsetWidth; sayEl.setAttribute("data-nudge", ""); }
  playBtn.textContent = state.playing ? "Pause" : "Play";
  backBtn.setAttribute("aria-disabled", String(state.frame === 0));
  nextBtn.setAttribute("aria-disabled", String(last));
  nextDemoBtn.toggleAttribute("data-done", complete);
  // The yellow cap is the next key. Once an example is done it is Return, for the next one.
  const want = playerWants(SX, state);
  const lit = capOn(want ? playerCap(want) : state.playing ? null : "Enter");
  const shown = keyEls();
  for (const map of Object.values(boardEls)) for (const [code, el] of map) {
    const solid = el.querySelector(".iso-solid");
    if (map === shown && code === lit) solid.setAttribute("data-lit", ""); else solid.removeAttribute("data-lit");
  }
  // On the playback's last frame no key is next: say what happens instead of
  // leaving the last key asked for.
  const legend = legendFor(want, lit) || (!want && state.playing ? "Example complete. The next example starts automatically." : "");
  if (legendEl.textContent !== legend) legendEl.textContent = legend;
  // One polite announcement per change a person makes. The playback says nothing.
  if (announce) {
    const where = complete ? "complete" : "step " + current + " of " + demo.steps;
    liveEl.textContent = typeof announce === "string" ? announce : demo.tab + " example, " + where + ". " + text;
  }
  syncMotion();
  body.dataset.sx = demo.id + ":" + state.frame;
}
function queue() {
  clearTimeout(sxTimer);
  syncMotion();
  if (!state.playing || !visible || document.hidden) return;
  sxTimer = setTimeout(() => {
    const next = playerAuto(SX, state);
    if (next.pressed) press(capOn(playerCap(next.pressed)), next.pressed.hold ? 0.9 : 0.2);
    set(next.state, false);
  }, SX[state.demo].frames[state.frame].dwell);
}
function set(next, announce) { state = next; render(announce); queue(); }
function stopPlayback() { if (state.playing) set(playerStop(state), false); }

// One key or click from a person. \`visual\` presses the cap for a moment; real
// keys hold their own cap down instead. \`down\` lists the letters a physical
// keyboard still holds, so a held direction key has to come up first.
const capOfAct = (act) => capOn(act.type === "key" ? (act.key === ";" ? "Semicolon" : "Key" + act.key.toUpperCase()) : act.type === "open" ? act.code : { space: "Space", delete: "Backspace", escape: "Escape", enter: "Enter" }[act.type]);
function dispatch(action, visual = true, down = []) {
  if (visual) press(action.press || capOfAct(action));
  const next = playerPress(SX, state, action, down);
  if (next === state) return;
  // A key typed with the caption and the keyboard scrolled away brings the caption back.
  if (!inView.has(sayEl) && !inView.has(stage)) sayEl.scrollIntoView({ block: "center", behavior: still.matches ? "auto" : "smooth" });
  set(next, true);
}
const pick = (index) => set(playerJump(SX, state, index, 0), true);

// ---- Keyboard practice ----
// Keys reach the examples only while the keyboard drawing has focus, and a
// person gives it focus on purpose: the Practice with my keyboard button, or a
// click on the drawing. Nothing moves focus by itself. Tab and Shift+Tab always
// pass through, in both directions. Letters are read by their position on a US
// keyboard (KeyboardEvent.code), the way Arpino reads its keys, so the cap that
// goes down and the letter the example receives are the same key on any
// layout. A key that prints another letter than the US one is marked, so that
// the answer to it does not name a letter that nobody has typed. Modifier
// combinations, text composition and auto-repeat never move an example, and
// keys the drawing does not show keep their browser behavior.
const MODS = new Set(MODIFIER_CODES);
const usLetter = (code) => (/^Key[A-Z]$/.test(code) ? code.slice(3).toLowerCase() : code === "Semicolon" ? ";" : code === "Slash" ? "/" : null);
const isLetter = (key) => key.length === 1 && key.toLowerCase() !== key.toUpperCase();
const KEYED = new Set(["Escape", "Backspace", "Delete", "Enter"]);
const heldLetters = (except) => [...physical].filter((code) => code !== except).map(usLetter).filter((letter) => letter && letter !== "/" && letter !== ";");
// Free Mode's click is a tap: it happens when Space comes up, and only if
// nothing else was pressed while it was down. \`spaceTap\` is the frame a
// pending tap belongs to.
let spaceTap = null;
const frameId = () => state.demo + ":" + state.frame;
function onKeyDown(event) {
  if (event.key === "Tab" || event.code === "Tab") return;
  if (event.isComposing || event.key === "Process" || event.keyCode === 229) return;
  const cap = capFor(boardId(), event.code);
  if (!cap) return; // unrepresented physical keys keep their browser behavior
  const { code } = event;
  // Any other key pressed while Space is down cancels the pending tap. A
  // direction key would make it a drag in Arpino, so the page says so.
  if (spaceTap && code !== "Space" && !event.repeat) {
    spaceTap = null;
    const letter = usLetter(code);
    if (letter && "wasd".includes(letter) && !MODS.has(code)) {
      hold(cap);
      event.preventDefault();
      dispatch({ type: "space", phase: "down" }, false, heldLetters(null));
      return;
    }
  }
  const combo = event.metaKey || event.ctrlKey || event.altKey;
  if (MODS.has(code) || !combo) hold(cap);
  if (combo || event.shiftKey) return;
  if (code === "Space") {
    event.preventDefault();
    if (event.repeat || held.space) return;
    held.space = true;
    const want = playerWants(SX, state);
    if (want && want.act === "space" && want.tap) {
      const next = playerPress(SX, state, { type: "space", phase: "down" }, heldLetters(code));
      if (next === state) { stopPlayback(); spaceTap = frameId(); }
      else set(next, true);
      return;
    }
    dispatch({ type: "space" }, false, heldLetters(code));
    return;
  }
  const letter = usLetter(code);
  const elsewhere = letter ? event.key.toLowerCase() !== letter : isLetter(event.key);
  const digit = /^Digit[1-9]$/.test(code) ? Number(code.slice(5)) - 1 : -1;
  if (event.repeat) { if (letter || elsewhere || KEYED.has(code) || (digit >= 0 && digit < SX.length)) event.preventDefault(); return; }
  if (code === "Escape") { event.preventDefault(); dispatch({ type: "escape" }, false); return; }
  if (code === "Backspace") { event.preventDefault(); dispatch({ type: "delete" }, false, heldLetters(code)); return; }
  if (code === "Delete") { event.preventDefault(); dispatch({ type: "forward-delete" }, false); return; }
  if (code === "Enter") { event.preventDefault(); dispatch({ type: "enter" }, false, heldLetters(code)); return; }
  if (digit >= 0 && digit < SX.length) { event.preventDefault(); pick(digit); return; }
  if (letter || elsewhere) { event.preventDefault(); dispatch({ type: "key", key: letter, elsewhere }, false, heldLetters(code)); }
}
function onKeyUp(event) {
  if (event.code === "Space") held.space = false;
  const cap = capFor(boardId(), event.code);
  if (cap) release(cap);
  // macOS sends no keyup for keys pressed while Command is held.
  if (event.code === "MetaLeft" || event.code === "MetaRight") for (const code of [...physical]) if (!MODS.has(code)) release(code);
  if (event.code === "Space" && spaceTap) {
    const pending = spaceTap;
    spaceTap = null;
    if (pending === frameId()) dispatch({ type: "space" }, false, heldLetters("Space"));
    return;
  }
  // Once every direction key is up, the warning to release them goes away.
  const cleared = playerKeysUp(SX, state, heldLetters(null));
  if (cleared !== state) set(cleared, false);
}
stage.addEventListener("keydown", onKeyDown);
stage.addEventListener("keyup", onKeyUp);
// Leaving practice takes back what only practice offers: "You can also press
// Return." goes from the caption, and from the status message without a new
// announcement (a polite region does not read out removed text).
// When a mouse press takes focus away, the caption waits for the button to
// come up, so the text under the pointer does not shift mid-click.
stage.addEventListener("blur", () => {
  releaseAll();
  const refresh = () => {
    if (practicing()) return;
    render(false);
    if (liveEl.textContent.includes(RETURN_HINT)) liveEl.textContent = "";
  };
  if (pointersDown.size) document.addEventListener("pointerup", () => setTimeout(refresh, 0), { once: true, capture: true });
  else refresh();
});
stage.addEventListener("focus", () => { stopPlayback(); render(false); });

// A lone tap of a modifier, checked across the document so that any other key
// or button held at the time cancels it, but sent only to keyboard practice.
// The limit is that of the app. See ModifierTapRecognizer there.
const LONE_KEYS = { MetaLeft: "the left Command key", MetaRight: "Right Command", AltLeft: "the left Option key", AltRight: "Right Option", ControlLeft: "Control", ControlRight: "Control", ShiftLeft: "Shift", ShiftRight: "Shift" };
const MODIFIER_FLAGS = { Meta: "metaKey", Alt: "altKey", Control: "ctrlKey", Shift: "shiftKey" };
const TAP_HOLD_LIMIT_MS = 350;
const keysDown = new Set();
const pointersDown = new Set();
let soleTap = null;
document.addEventListener("keydown", (event) => {
  const { code } = event;
  const otherModifierDown = Object.entries(MODIFIER_FLAGS).some(([prefix, flag]) =>
    event[flag] && !code.startsWith(prefix));
  const beginsTap = LONE_KEYS[code] && practicing() && !event.repeat && !event.isComposing
    && !otherModifierDown && keysDown.size === 0 && pointersDown.size === 0;
  soleTap = beginsTap ? { code, at: event.timeStamp } : null;
  // macOS browsers can omit keyup for non-modifiers pressed with Command.
  if (LONE_KEYS[code] || !event.metaKey) keysDown.add(code);
}, true);
document.addEventListener("pointerdown", (event) => {
  pointersDown.add(event.pointerId);
  soleTap = null;
}, true);
document.addEventListener("pointerup", (event) => { pointersDown.delete(event.pointerId); }, true);
document.addEventListener("pointercancel", (event) => { pointersDown.delete(event.pointerId); }, true);
document.addEventListener("wheel", () => { soleTap = null; }, { capture: true, passive: true });
document.addEventListener("focusout", () => { soleTap = null; }, true);
document.addEventListener("keyup", (event) => {
  keysDown.delete(event.code);
  const down = soleTap;
  soleTap = null;
  if (!down || event.code !== down.code || !practicing()) return;
  const elapsed = event.timeStamp - down.at;
  if (!Number.isFinite(elapsed) || elapsed < 0 || elapsed > TAP_HOLD_LIMIT_MS) return;
  if (event.code === "MetaRight" || event.code === "AltRight") dispatch({ type: "open", code: event.code }, false);
  else dispatch({ type: "lone", name: LONE_KEYS[event.code] }, false);
}, true);

// ---- Buttons and the drawing ----
// Native buttons keep their own keys: Return and Space press them, Tab moves on.
// Moving into the examples' controls stops the playback, so nothing changes
// under a focused control. Play and Pause is the one control that does not.
sxRoot.addEventListener("focusin", (event) => { if (event.target !== playBtn) stopPlayback(); });
sxRoot.addEventListener("click", (event) => {
  const hit = (name) => event.target.closest("[" + name + "]");
  const tab = hit("data-sx-tab"), act = hit("data-sx-act"), key = hit("data-sx-key"), step = hit("data-sx-step-go"), jump = hit("data-sx-jump");
  if (jump) {
    const target = document.getElementById(jump.getAttribute("href").slice(1));
    if (target) { event.preventDefault(); target.scrollIntoView({ block: "center", behavior: still.matches ? "auto" : "smooth" }); target.focus({ preventScroll: true }); }
    return;
  }
  if (!tab && !act && !key && !step) return;
  const demo = SX[state.demo];
  if (tab) set(playerJump(SX, state, Number(tab.dataset.sxTab), 0), true);
  else if (act) {
    const what = act.dataset.sxAct;
    if (act.getAttribute("aria-disabled") === "true") return;
    if (what === "play") {
      if (state.playing) set(playerStop(state), true);
      else set(playerJump(SX, state, state.demo, state.frame + 1 >= demo.frames.length ? 0 : state.frame, true), "Playing the " + demo.tab + " example.");
    } else if (what === "back" || what === "next") set(playerJump(SX, state, state.demo, state.frame + (what === "next" ? 1 : -1)), true);
    else if (what === "next-demo") set(playerNextDemo(SX, state), true);
    else if (what === "practice") {
      stage.focus({ preventScroll: true });
      stage.scrollIntoView({ block: "nearest", behavior: still.matches ? "auto" : "smooth" });
    }
  } else if (key) {
    const i = Number(key.dataset.sxKey);
    if (i === state.frame) press(capOn(playerCap(demo.keys[i])));
    set(playerJump(SX, state, state.demo, i + 1), true);
  } else set(playerJump(SX, state, state.demo, demo.keys.findIndex((k) => k.step === Number(step.dataset.sxStepGo))), true);
});
// A click on a cap of the drawing is that key, and starts keyboard practice.
const NAMES = { Tab: "Tab", CapsLock: "Caps Lock", Fn: "Fn", ...Object.fromEntries([..."1234567890"].map((digit) => ["Digit" + digit, digit])) };
svg.addEventListener("click", (event) => {
  const keyEl = event.target.closest("[data-key]");
  if (!keyEl) return;
  const code = keyEl.dataset.key;
  stage.focus({ preventScroll: true });
  if (code === "MetaRight" || code === "AltRight") dispatch({ type: "open", code });
  else if (code === "Space") dispatch({ type: "space" });
  else if (code === "Backspace") dispatch({ type: "delete" });
  else if (code === "Delete") dispatch({ type: "forward-delete", press: code });
  else if (code === capFor(boardId(), "Escape")) dispatch({ type: "escape" });
  else if (code === "Enter") dispatch({ type: "enter" });
  else if (/^Key[A-Z]$/.test(code)) dispatch({ type: "key", key: code.slice(3).toLowerCase() });
  else if (code === "Semicolon") dispatch({ type: "key", key: ";" });
  else if (code === "Slash") dispatch({ type: "key", key: "/", press: code });
  else if (/^Digit[1-9]$/.test(code) && Number(code.slice(5)) <= SX.length) { press(code); pick(Number(code.slice(5)) - 1); }
  // A modifier clicked here is the same tap as on a real keyboard.
  else if (LONE_KEYS[code]) dispatch({ type: "lone", name: LONE_KEYS[code], press: code });
  else dispatch({ type: "inert", name: NAMES[code] || "that key", press: code });
});

// The examples play while a part of the picture, the caption or the keyboard is in view. In a low window or at a high
// zoom, only one of them can be.
const inView = new Set();
const viewer = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) if (isIntersecting) inView.add(target); else inView.delete(target);
  visible = inView.size > 0;
  if (visible) run();
  queue();
});
for (const part of [sxRoot.querySelector(".sx-demos"), sayEl, stage]) viewer.observe(part);
document.addEventListener("visibilitychange", () => { if (document.hidden) resetDocumentInput(); else run(); queue(); });
window.addEventListener("pagehide", resetDocumentInput);
window.addEventListener("blur", resetDocumentInput);
// Turning Reduce Motion on stops the playback before anything is drawn again.
const onStill = () => { clearTimeout(sxTimer); if (still.matches && state.playing) state = playerStop(state); render(false); queue(); };
if (still.addEventListener) still.addEventListener("change", onStill); else still.addListener(onStill);

function applyTheme(light) {
  // Swapping boards: drop every held or animating cap on both boards, then
  // show the same step on the new board.
  releaseAll();
  body.dataset.theme = light ? "light" : "dark";
  render(false);
  themeBtn.textContent = light ? "Use dark theme" : "Use light theme";
}
themeBtn.addEventListener("click", () => applyTheme(body.dataset.theme !== "light"));
// Start in the Mac's own appearance. Focus stays wherever the visitor puts it.
applyTheme(matchMedia("(prefers-color-scheme: light)").matches);
`;
