// Pure data for the "How it works" pictures: flat Mac screens that show
// Arpino's overlay on example apps, one frame per key press. No DOM. The
// letters in every caption are worked out here from where the target sits on
// the screen, so the pictures and the words cannot disagree.

// The app's 16 grid keys, in order. Rows and columns both use this order, and
// the fine grid inside one square uses the same keys as a 4 x 4 block.
export const SX_KEYS = ["a", "s", "d", "f", "g", "h", "j", "k", "l", ";", "q", "w", "e", "r", "t", "y"];
export const SX_FINE = [SX_KEYS.slice(0, 4), SX_KEYS.slice(4, 8), SX_KEYS.slice(8, 12), SX_KEYS.slice(12, 16)];
export const SX_SCREEN = { w: 1280, h: 800 };
export const SX_CELL = { w: SX_SCREEN.w / 16, h: SX_SCREEN.h / 16 };
export const sxCap = (key) => (key === ";" ? ";" : key.toUpperCase());

// The three keys that reach a point: row letter, column letter, fine letter.
export function sxLabelAt(x, y) {
  const col = Math.floor(x / SX_CELL.w);
  const row = Math.floor(y / SX_CELL.h);
  const fineCol = Math.floor((x - col * SX_CELL.w) / (SX_CELL.w / 4));
  const fineRow = Math.floor((y - row * SX_CELL.h) / (SX_CELL.h / 4));
  return { row, col, fineRow, fineCol, keys: [SX_KEYS[row], SX_KEYS[col], SX_FINE[fineRow][fineCol]] };
}

// The close-up under each picture: a region of the screen, twice as wide as it
// is high, kept inside the screen. Its width is in screen units, so a smaller
// width magnifies more (the fine grid's letters need that).
export const SX_ZOOM_W = 320;
export function sxZoomOn(x, y, w = SX_ZOOM_W) {
  const h = w / 2;
  const clamp = (value, max) => Math.max(0, Math.min(max, value));
  return [clamp(Math.round(x - w / 2), SX_SCREEN.w - w), clamp(Math.round(y - h / 2), SX_SCREEN.h - h), w, h];
}
// The middle of a square's two-letter label.
const chipMiddle = ({ row, col }) => [col * SX_CELL.w + SX_CELL.w / 2, row * SX_CELL.h + SX_CELL.h / 2];

// ---- Grid, on a Mail window: the Reply button ----
export const SX_REPLY = { x: 602, y: 552, w: 96, h: 34 };
export const SX_GRID_TARGET = { x: SX_REPLY.x + SX_REPLY.w / 2, y: SX_REPLY.y + SX_REPLY.h / 2 + 0.25 };
export const SX_GRID_AT = sxLabelAt(SX_GRID_TARGET.x, SX_GRID_TARGET.y);
// Reply's neighbors sit clear of Reply's square: Arpino moves the pointer
// only when it finds one control in the chosen square, and this example shows that.
export const SX_MAIL_BUTTONS = [
  { x: SX_REPLY.x + 126, y: SX_REPLY.y, w: 104, h: SX_REPLY.h, label: "Forward" },
  { x: SX_REPLY.x + 240, y: SX_REPLY.y, w: 104, h: SX_REPLY.h, label: "Archive" },
];
const [gRow, gCol] = SX_GRID_AT.keys.map(sxCap);

// ---- Fine aim, in a full-screen poster editor ----
// All four swatches are in one main square. The orange button is centered
// on a fine spot. Its key comes from the same matrix as every other spot.
export const SX_SWATCHES = [
  { x: 1220, y: 18.75, color: "#b896fc" },
  { x: 1250, y: 18.75, color: "#ff8947" },
  { x: 1220, y: 38, color: "#47c5a3" },
  { x: 1250, y: 38, color: "#679ffc" },
];
export const SX_ORANGE = SX_SWATCHES[1];
export const SX_AIM_AT = sxLabelAt(SX_ORANGE.x, SX_ORANGE.y);
const [aRow, aCol, aFine] = SX_AIM_AT.keys.map(sxCap);
const aimZoom = sxZoomOn(SX_ORANGE.x, SX_ORANGE.y, 130);

// ---- Quick Mode, on a Files window: one letter on each control ----
// Everything a click can land on, also the three buttons of the window itself.
// The app gives out labels in screen order: top edge first, then left edge,
// then the order the controls were found. So the sidebar and the file rows
// take turns.
const QUICK_CONTROLS = [
  { id: "close", x: 157, y: 103, w: 14, h: 14 },
  { id: "minimize", x: 177, y: 103, w: 14, h: 14 },
  { id: "zoom", x: 197, y: 103, w: 14, h: 14 },
  { id: "back", x: 448, y: 96, w: 32, h: 28 },
  { id: "share", x: 900, y: 96, w: 64, h: 28, named: true },
  { id: "search", x: 976, y: 96, w: 148, h: 28 },
  { id: "recents", x: 150, y: 170, w: 270, h: 32 },
  { id: "documents", x: 150, y: 206, w: 270, h: 32 },
  { id: "downloads", x: 150, y: 242, w: 270, h: 32 },
  { id: "desktop", x: 150, y: 278, w: 270, h: 32 },
  { id: "pictures", x: 150, y: 314, w: 270, h: 32 },
  { id: "row0", x: 440, y: 164, w: 690, h: 40 },
  { id: "row1", x: 440, y: 204, w: 690, h: 40 },
  { id: "row2", x: 440, y: 244, w: 690, h: 40 },
  { id: "row3", x: 440, y: 284, w: 690, h: 40 },
  { id: "row4", x: 440, y: 324, w: 690, h: 40 },
];
// The app's label for one letter, by the app's own rules: on a small control it
// is smaller, and on a wide one it stands near the right end, so that the name
// stays readable. The click still goes to the middle of the control.
function quickLabel({ x, y, w, h }) {
  const [width, height] = w < 20 ? [18, 16] : [24, 24];
  const right = w > 400 ? x + 300 : x + w - 12;
  const isWide = w >= Math.max(72, 2 * h);
  return { x: isWide ? right - width : x + (w - width) / 2, y: y + (h - height) / 2, w: width, h: height };
}
export const SX_QUICK_TARGETS = QUICK_CONTROLS
  .map((target, ordinal) => ({ ...target, ordinal }))
  .sort((a, b) => a.y - b.y || a.x - b.x || a.ordinal - b.ordinal)
  .map((target, i) => ({ ...target, key: SX_KEYS[i], cx: target.x + target.w / 2, cy: target.y + target.h / 2, label: quickLabel(target) }));
export const SX_QUICK_PICK = SX_QUICK_TARGETS.find((target) => target.id === "downloads");
const qKey = sxCap(SX_QUICK_PICK.key);

// ---- Free Mode, on a Music window: steer onto the small Play button ----
export const SX_PLAY = { x: 640, y: 666, r: 19 };
export const SX_FREE_START = { x: 470, y: 440 };

// ---- Drag, on a task board: move a card from To do into the gap in Done ----
// Two letters are enough at each end: U picks up and drops in the middle of the
// chosen square. Cards sit on the grid's own pitch, so the middle of a square is
// on a card.
export const SX_BOARD = { cols: [372, 612, 852], w: 216, h: 40, top: 205, pitch: SX_CELL.h };
const slot = (col, row) => ({ x: SX_BOARD.cols[col], y: SX_BOARD.top + row * SX_BOARD.pitch, w: SX_BOARD.w, h: SX_BOARD.h });
const squareMiddle = (x, y) => ({ x: (Math.floor(x / SX_CELL.w) + 0.5) * SX_CELL.w, y: (Math.floor(y / SX_CELL.h) + 0.5) * SX_CELL.h });
export const SX_DRAG_CARD = slot(0, 0);
export const SX_DRAG_GAP = slot(2, 1);
export const SX_DRAG_FROM = squareMiddle(SX_DRAG_CARD.x + 70, SX_DRAG_CARD.y + SX_DRAG_CARD.h / 2);
export const SX_DRAG_TO = squareMiddle(SX_DRAG_GAP.x + 70, SX_DRAG_GAP.y + SX_DRAG_GAP.h / 2);
export const SX_DRAG_FROM_AT = sxLabelAt(SX_DRAG_FROM.x, SX_DRAG_FROM.y);
export const SX_DRAG_TO_AT = sxLabelAt(SX_DRAG_TO.x, SX_DRAG_TO.y);
const [dRow, dCol] = SX_DRAG_FROM_AT.keys.map(sxCap);
const [tRow, tCol] = SX_DRAG_TO_AT.keys.map(sxCap);

const HOME = { grid: [430, 330], quick: [700, 430], free: [SX_FREE_START.x, SX_FREE_START.y], drag: [700, 440] };

// ---- Status lines ----
// The app's own words on screen for each state, with Pointer Actions on. The
// page shows them as text under the picture. Only Free Mode is shortened: the
// app also names the scroll, speed and button keys. The note under the
// examples says so. A test of the app reads this list and compares it.
export const SX_STATUS = {
  full: "Type a row key",
  row: "Type a column key",
  square: "Choose a small cell",
  target: "Target found · Space to click",
  choices: `1 of ${SX_SWATCHES.length} · Tab for next`,
  quick: "/ to search · Tab to choose an area",
  typed: `Quick Mode · Typed ${qKey} · Space to click · Z to double-click · N to right-click · X to middle-click · Return: Click · Escape to close`,
  free: "FREE · WASD to move · G for the grid · Escape to close",
  held: "Holding the item · Tap U to drop it here · Choose the destination, or M for Free Mode · Escape releases it here",
  aimed: "Holding the item · Tap U to drop it at the mark · Choose the destination, or M for Free Mode · Escape releases it here",
};

// ---- Keys ----
// `step` is the numbered step the key belongs to. `letter` marks a grid letter,
// the kind Delete takes back. `does` is what the key does at that point, for
// the key's spoken name ("U, pick up, key 4 of 7"); `how`, where set, is
// printed under the key.
const tapCommand = (step, does) => ({ cap: "Right ⌘", how: "tap", act: "open", code: "MetaRight", name: "Right Command", step, does });
const tapOption = (step, does) => ({ cap: "Right ⌥", how: "tap", act: "open", code: "AltRight", name: "Right Option", step, does });
const gridKey = (cap, step, does) => ({ cap, act: "key", key: cap.toLowerCase(), letter: true, step, does });
const modeKey = (cap, step, does, extra = {}) => ({ cap, act: "key", key: cap.toLowerCase(), step, does, ...extra });
const spaceKey = (step, does, extra = {}) => ({ cap: "Space", act: "space", step, does, ...extra });
const escKey = (step, does) => ({ cap: "Esc", act: "escape", step, does });
// What the app would do with a key the example does not use at that frame.
// Only sentences checked against the app's source belong here; anything else
// gets a reply about this page alone (see player.mjs). The status lines offer
// some of these keys, so the answer to them has to agree with them.
const CENTER = { screen: "the center of the display", row: "the center of that row", square: "the center of that square" };
const TO_QUICK_MODE = "tapping Right Option would change to Quick Mode.";
const TO_GRID = "tapping Right Command would change to the grid.";
const OPENING_KEYS = {
  "open:MetaRight": "tapping Right Command again would open a grid for the front window.",
  "open:AltRight": TO_QUICK_MODE,
};
// Return does the selected action. That is a click until a person selects
// another one with the Page keys or V.
const returnClicks = (where) => `Return would click ${where} too, by default.`;
// The keys that work at every step of a selection.
const inGrid = (at) => ({ space: `Space would click ${CENTER[at]}.`, enter: returnClicks(CENTER[at]), ...OPENING_KEYS });
const fullGrid = inGrid("screen");
const pickedRow = inGrid("row");
// A control or a spot is marked, and the example clicks it with Space.
const marked = (more) => ({ enter: returnClicks("here"), ...OPENING_KEYS, ...more });
// Free Mode's Space is a held mouse button: a tap at rest clicks, but with a
// direction key down it drags. Return also exits, so the next keys can type.
const inFreeMode = { enter: "Return clicks at the pointer and leaves Free Mode so you can type.", "key:g": "G would bring back the grid." };
const steering = { space: "Space would click at the pointer, once every direction key is up.", ...inFreeMode };
// Free Mode's mark stays where the mode opened, and shows the direction that is
// held. The pointer moves without a mark of its own.
const held = (direction, ms) => ({ show: ["paused", "free", `origin-${direction}`], status: SX_STATUS.free, ms });
// While an item is held, the opening keys do nothing: they cannot leave a
// button down behind another mode.
const HOLDING = "the opening keys do nothing while you hold an item.";
const DRAG_HELD = { "open:MetaRight": HOLDING, "open:AltRight": HOLDING, enter: "U drops the card. Return does not.", "key:m": "M would change to Free Mode with the card still held." };
// A row that is not the Reply button's, for the Undo example to pick by mistake.
export const SX_WRONG_ROW = "D";

// A frame is the screen after one more key: frame 0 is the app untouched and
// frame n comes after the first n keys. `show` names the drawing layers that
// are visible, `ptr` is where the pointer rests, `status` is the app's status
// line ("" when the overlay is closed) and `zoom` the close-up region.
// `say` tells what is on screen and ends by asking for the next key.
//
// Every example shows Arpino with Pointer Actions turned on, and says so. The
// pointer in a drawing moves only when the app would move it: on a click, in
// Free Mode, on a drag's pick-up and drop, and when it is the only control in
// the chosen square.
const gridZoom = sxZoomOn(SX_GRID_TARGET.x, SX_GRID_TARGET.y);
const quickZoom = sxZoomOn(SX_QUICK_PICK.cx, SX_QUICK_PICK.cy);
const undoZoom = sxZoomOn(SX_CELL.w * 2, SX_KEYS.indexOf(SX_WRONG_ROW.toLowerCase()) * SX_CELL.h + SX_CELL.h / 2);
const cardZoom = sxZoomOn(SX_DRAG_CARD.x + SX_DRAG_CARD.w / 2, SX_DRAG_CARD.y + SX_DRAG_CARD.h / 2);
export const SX_DEMOS = {
  grid: {
    tab: "Grid",
    sub: "Choose a spot",
    app: "Mail",
    alt: `Mail with Pointer Actions on. ${gRow} and ${gCol} select a square. Arpino finds only Reply there, outlines it and moves the pointer to it. Space clicks Reply.`,
    // Arpino has moved the pointer onto Reply by frame 3, so Esc and Delete leave it there.
    also: { 1: fullGrid, 2: pickedRow, 3: marked({ delete: "Delete goes back to the chosen square. The pointer stays on Reply." }) },
    keep: 3,
    keepNote: "The overlay closed without a click. The pointer stayed on Reply.",
    keys: [tapCommand(1, "open the grid"), gridKey(gRow, 2, "choose the row"), gridKey(gCol, 2, "choose the column"), spaceKey(3, "click")],
    steps: [
      { title: "Tap Right Command", text: "Letters cover the display that has the pointer." },
      { title: `Type ${gRow}, then ${gCol} for Reply`, text: "Arpino looks for controls in this square and outlines the first one. If it is the only one, the pointer goes there when you release the second letter." },
      { title: "Check the outline. Press Space.", text: "With Pointer Actions on, Arpino clicks the outlined button." },
    ],
    frames: [
      { show: ["idle"], ptr: HOME.grid, dwell: 2600, status: "", zoom: gridZoom, say: "Reply to Maya without reaching for the mouse. Tap Right Command." },
      { show: ["idle", "dim", "labels", "see-full"], ptr: HOME.grid, dwell: 3400, status: SX_STATUS.full, zoom: gridZoom, say: `Letters cover the screen, two on every square. Reply is under ${gRow}${gCol}. Press ${gRow}.` },
      { show: ["idle", "row", "see-row"], ptr: HOME.grid, dwell: 2600, status: SX_STATUS.row, zoom: gridZoom, say: `Only the selected row stays. Press ${gCol}.` },
      { show: ["idle", "target"], ptr: [SX_GRID_TARGET.x, SX_GRID_TARGET.y], glide: 700, dwell: 3600, status: SX_STATUS.target, zoom: gridZoom, say: "Arpino found just one control here. It outlines Reply and moves the pointer there. No click yet. Press Space." },
      { show: ["clicked"], ptr: [SX_GRID_TARGET.x, SX_GRID_TARGET.y], dwell: 3400, status: "", zoom: gridZoom, say: "Arpino clicks Reply. The overlay closes." },
    ],
  },
  quick: {
    tab: "Quick Mode",
    sub: "Labels on controls",
    app: "Files",
    alt: `A drawing of a Mac screen with a Files window, with Arpino's Pointer Actions turned on. This example shows Quick Mode labels on the buttons and rows it can use. ${qKey} selects the Downloads folder, and Space clicks it.`,
    keys: [tapOption(1, "open Quick Mode"), gridKey(qKey, 2, "choose Downloads"), spaceKey(3, "click")],
    also: {
      1: {
        "key:/": "/ starts a search by name, but it won’t find the Downloads row.",
        "key:b": "B does nothing here. In a window with checkboxes, it keeps Quick Mode open.",
        "key:m": "M would change to Free Mode, with the pointer where it is.",
        "open:MetaRight": TO_GRID,
      },
      2: {
        enter: returnClicks("here"),
        "key:z": "Z would double-click here.",
        "key:n": "N would right-click here.",
        "key:x": "X would middle-click here.",
        "key:m": "M would move the pointer to Downloads and change to Free Mode.",
        "open:MetaRight": TO_GRID,
      },
    },
    steps: [
      { title: "Tap Right Option", text: "Wait for the labels. You may see “Loading controls…” while the page moves. Some apps share only a few controls or none." },
      { title: `Press ${qKey} for Downloads`, text: "Type the label you see. It can change when you open a different folder." },
      { title: "Check the label. Press Space.", text: "With Pointer Actions on, Arpino clicks that control." },
    ],
    frames: [
      { show: ["docs"], ptr: HOME.quick, dwell: 2600, status: "", zoom: quickZoom, say: "This example uses a Files window. You want the Downloads folder. Tap Right Option." },
      { show: ["docs", "qlabels", "see-quick"], ptr: HOME.quick, dwell: 3400, status: SX_STATUS.quick, zoom: quickZoom, say: `Arpino labels the controls it can use. In this window, Downloads is ${qKey}. Press ${qKey}.` },
      { show: ["docs", "qpick"], ptr: HOME.quick, dwell: 2800, status: SX_STATUS.typed, zoom: quickZoom, say: "The other labels disappear. Arpino has not clicked yet. Press Space." },
      { show: ["dl"], ptr: [SX_QUICK_PICK.cx, SX_QUICK_PICK.cy], dwell: 3400, status: "", zoom: quickZoom, say: "Arpino clicks Downloads. The folder opens." },
    ],
  },
  free: {
    tab: "Free Mode",
    sub: "Steer the pointer",
    app: "Music",
    alt: "Music with Pointer Actions on. M switches from Grid to Free Mode. Hold D, release it, then hold S to reach Play. Release S and tap Space to click. Esc leaves Free Mode.",
    keys: [tapCommand(1, "open the grid"), modeKey("M", 1, "Free Mode"), modeKey("D", 2, "move right", { how: "hold", hold: true }), modeKey("S", 2, "move down", { how: "hold", hold: true }), spaceKey(3, "click", { tap: true }), escKey(3, "leave Free Mode")],
    also: {
      1: fullGrid,
      2: steering, 3: steering, 4: inFreeMode, 5: inFreeMode,
    },
    keep: 3, // from here the reader has steered the pointer, and Esc leaves it where it is
    steer: 2, // from here Free Mode is open: any of W, A, S and D held holds up the next step
    steps: [
      { title: "Tap Right Command. Press M.", text: "The grid disappears. Direction keys now move the pointer." },
      { title: "Hold W, A, S or D", text: "In Arpino, hold a direction key to move the pointer. Release the key to stop. An arrow key moves it by exactly one point. On this page, one press shows each movement." },
      { title: "Tap Space, then Esc", text: "With Pointer Actions on, tap Space at rest to click and stay in Free Mode. Esc closes it. To click a text field and start typing, use Return instead of Space." },
    ],
    frames: [
      { show: ["paused"], ptr: HOME.free, dwell: 2800, status: "", zoom: sxZoomOn(...HOME.free), say: "This example uses a Music player. The Play button is small, so you steer to it. Tap Right Command." },
      { show: ["paused", "dim", "labels"], ptr: HOME.free, dwell: 2600, status: SX_STATUS.full, zoom: sxZoomOn(...HOME.free), say: "The grid opens. Press M to enter Free Mode." },
      { show: ["paused", "free", "origin"], ptr: HOME.free, dwell: 3000, status: SX_STATUS.free, zoom: sxZoomOn(...HOME.free), say: "The grid disappears. The FREE label shows that direction keys move the pointer. Hold D to go right." },
      { show: ["paused", "free", "origin"], waiting: held("right", 1100), ptr: [SX_PLAY.x, SX_FREE_START.y], glide: 1100, dwell: 3000, status: SX_STATUS.free, zoom: sxZoomOn(SX_PLAY.x, SX_FREE_START.y), say: "Release D, then hold S to move down." },
      { show: ["paused", "free", "origin"], waiting: held("down", 1300), ptr: [SX_PLAY.x, SX_PLAY.y], glide: 1300, dwell: 3000, status: SX_STATUS.free, zoom: sxZoomOn(SX_PLAY.x, SX_PLAY.y), say: "Release S at Play. Tap Space with all direction keys up." },
      { show: ["playing", "free"], ptr: [SX_PLAY.x, SX_PLAY.y], dwell: 3400, status: SX_STATUS.free, zoom: sxZoomOn(SX_PLAY.x, SX_PLAY.y), say: "Arpino clicks Play. The music starts. Free Mode stays open. Press Esc to leave it." },
      { show: ["playing"], ptr: [SX_PLAY.x, SX_PLAY.y], dwell: 3400, status: "", zoom: sxZoomOn(SX_PLAY.x, SX_PLAY.y), say: "Free Mode closes. The music keeps playing." },
    ],
  },
  drag: {
    tab: "Drag",
    sub: "Pick up and drop",
    app: "Tasks",
    alt: `A drawing of a Mac screen with a task board, with Arpino's Pointer Actions turned on. ${dRow} and ${dCol} choose the Book flights card and U picks it up. ${tRow} and ${tCol} choose the gap in the Done column and U drops the card there.`,
    keys: [tapCommand(1, "open the grid"), gridKey(dRow, 1, "choose the row"), gridKey(dCol, 1, "choose the column"), modeKey("U", 2, "pick up", { how: "pick up" }), gridKey(tRow, 2, "choose the row"), gridKey(tCol, 2, "choose the column"), modeKey("U", 3, "drop", { how: "drop" })],
    held: 4, // from here the card is held, and Esc lets go of it where the pointer is
    also: {
      1: { ...fullGrid, "key:u": "U would start a drag here too, and then ask for the item." },
      2: { ...pickedRow, "key:u": `U would pick up at ${CENTER.row}.` },
      3: inGrid("square"),
      4: { ...DRAG_HELD, "key:u": "U would drop the card at the pointer." },
      5: { ...DRAG_HELD, "key:u": `U would drop the card in ${CENTER.row}.` },
      6: DRAG_HELD,
    },
    steps: [
      { title: `Type ${dRow}, then ${dCol} for the card`, text: "Tap Right Command first. Two letters choose a square, and its center is on the card." },
      { title: "Press U to pick it up", text: "Then type the letters at the destination. You hold no key in between." },
      { title: "Press U again to drop it", text: "With Pointer Actions on, Arpino moves the card to the center of that square and lets go there. Check that the card is free." },
    ],
    frames: [
      { show: ["src", "before"], ptr: HOME.drag, dwell: 2800, status: "", zoom: cardZoom, say: "This example uses a task board. You want to move Book flights into Done. Tap Right Command." },
      { show: ["src", "before", "dim", "labels", "see-full"], ptr: HOME.drag, dwell: 3400, status: SX_STATUS.full, zoom: sxZoomOn(...chipMiddle(SX_DRAG_FROM_AT)), say: `Letters cover the screen. Book flights is under ${dRow}${dCol}. Press ${dRow}.` },
      { show: ["src", "before", "row", "see-row"], ptr: HOME.drag, dwell: 2400, status: SX_STATUS.row, zoom: sxZoomOn(...chipMiddle(SX_DRAG_FROM_AT)), say: `Only the selected row stays. Press ${dCol}.` },
      { show: ["src", "before", "fine"], ptr: HOME.drag, dwell: 3200, status: SX_STATUS.square, zoom: sxZoomOn(SX_DRAG_FROM.x, SX_DRAG_FROM.y, 180), say: "That square is on the card. Nothing has moved yet. Press U to pick the card up." },
      { show: ["lifted", "before", "dim", "labels", "see2-full"], ptr: [SX_DRAG_FROM.x, SX_DRAG_FROM.y], dwell: 3800, status: SX_STATUS.held, zoom: sxZoomOn(...chipMiddle(SX_DRAG_TO_AT)), say: `Arpino holds the card at the pointer. The gap in Done is under ${tRow}${tCol}. Press ${tRow}.` },
      { show: ["lifted", "before", "row2", "see2-row"], ptr: [SX_DRAG_FROM.x, SX_DRAG_FROM.y], dwell: 2400, status: SX_STATUS.aimed, zoom: sxZoomOn(...chipMiddle(SX_DRAG_TO_AT)), say: `Only the selected row stays. Press ${tCol}.` },
      { show: ["lifted", "before", "fine2"], ptr: [SX_DRAG_FROM.x, SX_DRAG_FROM.y], dwell: 3200, status: SX_STATUS.aimed, zoom: sxZoomOn(SX_DRAG_TO.x, SX_DRAG_TO.y), say: "That square is the gap in Done. The card has not moved yet. Press U to drop the card there." },
      { show: ["after", "carried", "landed"], ptr: [SX_DRAG_TO.x, SX_DRAG_TO.y], glide: 900, dwell: 3800, status: "", zoom: sxZoomOn(SX_DRAG_GAP.x + SX_DRAG_GAP.w / 2, SX_DRAG_GAP.y + SX_DRAG_GAP.h / 2), say: "Arpino moves the card into Done and lets go of it." },
    ],
  },
  aim: {
    tab: "Fine aim",
    sub: "Pick one of four",
    app: "Posters",
    alt: `A full-screen poster editor with Pointer Actions on. ${aRow} and ${aCol} select four color buttons. Arpino may outline the first one. ${aFine} selects the upper-right button. Space turns the sky orange.`,
    keys: [tapCommand(1, "open the grid"), gridKey(aRow, 1, "choose the top row"), gridKey(aCol, 1, "choose the last column"), gridKey(aFine, 2, "aim at orange"), spaceKey(3, "apply orange")],
    also: {
      1: fullGrid, 2: pickedRow,
      3: marked({ space: "Space would click the outlined button, or else the center of the square.", delete: "Delete would remove the outline, or else go back to the row." }),
      4: marked(),
    },
    steps: [
      { title: `Tap Right Command. Type ${aRow}, then ${aCol}.`, text: "All four color buttons fit in one square. Look at the close-up." },
      { title: `Press ${aFine} for the upper right`, text: `Type ${aRow} ${aCol} ${aFine} in one go. Choose Fine aim again and pause after ${aCol}. Even if Arpino outlines another button, ${aFine} picks the same spot.` },
      { title: "Check the orange button. Press Space.", text: "With Pointer Actions on, Space applies the color. Until then, the sky stays blue." },
    ],
    frames: [
      { show: ["blue"], ptr: HOME.grid, dwell: 2700, status: "", zoom: aimZoom, say: "Turn the sky orange. Find the four color buttons in the top right. Tap Right Command." },
      { show: ["blue", "dim", "labels", "see-full"], ptr: HOME.grid, dwell: 3200, status: SX_STATUS.full, zoom: aimZoom, say: `The colors are under ${aRow}${aCol}. Press ${aRow} for the top row.` },
      { show: ["blue", "row", "see-row"], ptr: HOME.grid, dwell: 2600, status: SX_STATUS.row, zoom: aimZoom, say: `Press ${aCol} for the last square in this row.` },
      { show: ["blue", "target"], ptr: HOME.grid, dwell: 4400, status: SX_STATUS.choices, zoom: aimZoom,
        waiting: { show: ["blue", "fine", "see-fine"], status: SX_STATUS.square, ms: 1100 },
        say: `Press ${aFine} for the upper-right button, even if Arpino outlines the one on the left.` },
      { show: ["blue", "orange-target"], ptr: HOME.grid, dwell: 3500, status: SX_STATUS.target, zoom: aimZoom, say: `${aFine} selects orange. The sky is still blue. Check the outline. Press Space.` },
      { show: ["orange"], ptr: [SX_ORANGE.x, SX_ORANGE.y], glide: 450, dwell: 3500, status: "", zoom: aimZoom, say: "The sky turns orange. The overlay closes." },
    ],
  },
  undo: {
    tab: "Undo",
    sub: "Change your mind",
    app: "Mail",
    alt: `A drawing of a Mac screen with a Mail window. The wrong row of the grid, ${SX_WRONG_ROW}, is picked. Delete brings the whole grid back, and Esc closes the overlay without a click.`,
    also: { 1: fullGrid, 2: pickedRow, 3: fullGrid },
    keys: [tapCommand(1, "open the grid"), gridKey(SX_WRONG_ROW, 1, "choose the wrong row"), { cap: "Delete", act: "delete", step: 2, does: "step back" }, escKey(3, "close the overlay")],
    steps: [
      { title: "Select the wrong row", text: "Open the grid. Select the wrong row to try Delete." },
      { title: "Press Delete", text: "Here, Delete removes the row letter and brings back the whole grid." },
      { title: "Press Esc", text: "The overlay closes without a click." },
    ],
    frames: [
      { show: [], ptr: HOME.grid, dwell: 2800, status: "", zoom: undoZoom, say: "Delete removes a grid letter. Esc closes the overlay. Tap Right Command." },
      { show: ["dim", "labels"], ptr: HOME.grid, dwell: 3200, status: SX_STATUS.full, zoom: undoZoom, say: `Reply is in row ${gRow}. To try undo, press ${SX_WRONG_ROW}.` },
      { show: ["rowbad"], ptr: HOME.grid, dwell: 3000, status: SX_STATUS.row, zoom: undoZoom, say: "You selected the wrong row. Press Delete to remove that letter." },
      { show: ["dim", "labels"], ptr: HOME.grid, dwell: 3200, status: SX_STATUS.full, zoom: undoZoom, say: "The whole grid is back. To leave without clicking anything, press Esc." },
      { show: [], ptr: HOME.grid, dwell: 3400, status: "", zoom: undoZoom, say: "The overlay closes without a click." },
    ],
  },
};
// Keep the first five practice shortcuts stable.
export const SX_DEMO_ORDER = ["grid", "quick", "free", "drag", "undo", "aim"];
