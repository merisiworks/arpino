// Pure rules for stepping through the examples by hand or by themselves. No
// DOM and no timers. An example is a list of keys; frame 0 is the app before
// any key and frame n is the screen after the first n keys. The page inlines
// this file and passes it the plain data from screens.mjs.
//
// A key is { act, cap, step, name?, code?, key?, letter?, hold?, tap? }. The
// page prints `cap` on it, and `step` is the step card it belongs to.
//   act "open"   a lone tap of Right Command or Right Option (`code`, `name`)
//   act "key"    one letter (`key`, lower case); `letter` marks a grid letter,
//                which Delete can take back
//   act "space" | "delete" | "escape"
//
// An example follows one path, but the app accepts more keys than the next one.
// A reply to such a key says something about the app only where that has been
// checked against the app's source: `also` lists those, frame by frame, as
// { frame: { "space" | "enter" | "open:MetaRight" | "key:u": "what Arpino would do." } }.
// Every other reply speaks about this page alone and promises nothing about
// the app. `keep` is the first frame from which the pointer has been moved by
// the reader's own keys, so that Esc leaves it there; `keepNote` is what Esc
// then says, when the default wording does not fit.
// `held` is the first frame in which an item is held.
//
// A direction key the reader holds down (`hold`) has to come up before the
// next step: `down` lists the letters still held on a physical keyboard. From
// frame `steer` on, Free Mode is open and every one of W, A, S and D moves the
// pointer, so any of them held holds up the next step, whatever the script
// uses. Esc is never held up.
//
// A Space marked `tap` is Free Mode's click: a key press comes as
// { type: "space", phase: "down" }, which changes nothing, and the click
// happens on the matching key-up ({ type: "space" }). An on-screen tap sends
// the key-up alone.
//
// State is { demo, frame, playing, note, rest, watched? }. `rest`, when set, is
// the frame whose pointer position still holds although the picture has moved
// on: Esc during a drag lets go where the pointer is and does not send it
// anywhere. `watched` is true while the example stands where the playback has
// left it, so nobody has done a step in it yet.

// Without the playback, the first example shows its open grid at once.
export const playerStart = (playing) => {
  const first = { demo: 0, frame: 0, playing: true, note: null, rest: null };
  return playing ? first : playerStop({ ...first, frame: 1 });
};
export const playerStop = (state) => ({ ...state, playing: false, watched: true });

// The key the example wants next, or null once the example is finished.
export const playerWants = (demos, state) => demos[state.demo].keys[state.frame] || null;

// The cap on the drawn keyboard that stands for a key. Mac "delete" is Backspace.
export function playerCap(key) {
  if (!key) return null;
  if (key.act === "open") return key.code;
  if (key.act === "key") return key.key === ";" ? "Semicolon" : "Key" + key.key.toUpperCase();
  return { space: "Space", delete: "Backspace", escape: "Escape" }[key.act];
}

// How to ask for a key, in the caption's own words.
export function playerAsk(key) {
  if (key.act === "open") return `Tap ${key.name}, or press Return.`;
  if (key.act === "key") return `${key.hold ? "Hold" : "Press"} ${key.cap}.`;
  if (key.act === "space") return key.tap ? "Tap Space." : "Press Space.";
  return { delete: "Press Delete.", escape: "Press Esc." }[key.act];
}

const STEER = ["w", "a", "s", "d"];
export const PLAYER_RELEASE_SPACE = "Release all direction keys, then tap Space.";

// The letters in `down` that hold up the next step.
function holdingUp(demos, state, down) {
  const demo = demos[state.demo];
  if (demo.steer !== undefined && state.frame >= demo.steer) return STEER.filter((letter) => down.includes(letter));
  return demo.keys.filter((key) => key.hold && down.includes(key.key)).map((key) => key.key);
}

// A warning to release a direction key goes away once every such key is up.
export function playerKeysUp(demos, state, down = []) {
  if (!state.note || !state.note.release || holdingUp(demos, state, down).length) return state;
  return { ...state, note: null };
}

const PLAYER_OPENERS = { MetaRight: "Right Command", AltRight: "Right Option" };
export const PLAYER_DONE = "Example complete. Choose Next example.";
const NOT_STARTED = "This example hasn't started yet.";
// What the page says about a key that the app accepts here, though the example goes another way.
export const playerAside = (want, would) => `This example uses ${want.cap} next. In Arpino, ${would}`;

// One step by a person. Returns the next state; `note` replaces the caption
// when the key did something other than move on.
//
// Letters are read by their place on a US keyboard. `elsewhere` marks one that
// prints something else on the person's own keyboard. If it is not the wanted
// key, its US name would mean nothing to them.
export function playerPress(demos, state, action, down = []) {
  const demo = demos[state.demo];
  const want = playerWants(demos, state);
  const go = (frame, note = null, index = state.demo, rest = null) => ({ demo: index, frame, playing: false, note, rest });
  const info = (text) => ({ kind: "info", text });
  const stay = (text, kind = "warn") => ({ ...state, playing: false, note: { kind, text } });
  const forward = () => go(state.frame + 1);
  // In Arpino a held direction key keeps moving the pointer, and Space with a
  // direction key down drags. The next step waits until the key is released.
  // Esc always gets out.
  const holding = want && want.act !== "escape" && action.type !== "escape" ? holdingUp(demos, state, down) : [];
  if (holding.length) {
    const text = want.act === "space" ? PLAYER_RELEASE_SPACE : `Release ${holding.map((letter) => letter.toUpperCase()).join(" and ")} before pressing ${want.cap}.`;
    return { ...state, playing: false, note: { kind: "warn", text, release: true } };
  }
  const token = action.type === "key" ? "key:" + action.key : action.type === "open" ? "open:" + action.code : action.type;
  const wanted = want && want.act === (action.type === "enter" ? "open" : action.type) && (want.act !== "key" || want.key === action.key) && (want.act !== "open" || action.type === "enter" || want.code === action.code);
  // Someone who has watched the playback and now taps the opening key wants to try the example: start it for them.
  const opens = action.type === "enter" || (action.type === "open" && action.code === demo.keys[0].code);
  if (state.watched && state.frame > 0 && want && opens) return go(1);
  const other = !wanted && want && !action.elsewhere && demo.also && demo.also[state.frame] && demo.also[state.frame][token];
  if (other) return stay(playerAside(want, other), "info");
  switch (action.type) {
    case "enter":
      if (!want) return playerNextDemo(demos, state);
      if (want.act === "open") return forward();
      return stay(`Return doesn't advance this step. ${playerAsk(want)}`);
    case "open":
      if (!want) return action.code === demo.keys[0].code ? go(1) : stay(`This one opens with ${demo.keys[0].name}.`);
      if (want.act !== "open") return stay(`The example is open. This tap has no effect on this page. ${playerAsk(want)}`);
      return action.code === want.code ? forward() : stay(`That was ${PLAYER_OPENERS[action.code]}. This one opens with ${want.name}.`);
    case "lone":
      // Another modifier tapped on its own. It only matters while waiting for the opening tap.
      return want && want.act === "open" ? stay(`That was ${action.name}. ${playerAsk(want)}`) : state;
    case "key":
      if (want && want.act === "key" && want.key === action.key) return forward();
      break;
    case "space":
      if (want && want.act === "space") return want.tap && action.phase === "down" ? state : forward();
      break;
    case "delete":
      if (want && want.act === "delete") return forward();
      if (!want) return stay(PLAYER_DONE, "info");
      if (state.frame === 0) return stay(`${NOT_STARTED} ${playerAsk(want)}`);
      if (demo.keys[state.frame - 1].letter) return go(state.frame - 1, info(`Taken back. ${playerAsk(demo.keys[state.frame - 1])}`));
      return stay(`There is no letter to take back. ${playerAsk(want)}`);
    case "escape":
      if (want && want.act === "escape") return forward();
      if (!want) return go(0);
      if (state.frame === 0) return stay(`${NOT_STARTED} ${playerAsk(want)}`, "info");
      // While an item is held, Esc asks the app to let go of it where the pointer is. It never
      // undoes a move, and it never finishes a move that choosing a square had only planned.
      // macOS can refuse a release, so the reply says to check. The overlay closes on the
      // untouched board, and the pointer rests where it let go.
      if (demo.held && state.frame >= demo.held) return go(0, info("The card was released at the pointer, so it’s still in To do. On your Mac, check that it’s free."), state.demo, demo.held);
      // After steering, the pointer is wherever the reader left it.
      if (demo.keep && state.frame >= demo.keep) return go(0, info(demo.keepNote || "The overlay closed without a click. The pointer stayed where you stopped."), state.demo, state.frame);
      return go(0, info("The overlay closed without a click."));
    default:
      break;
  }
  if (!want) return stay(PLAYER_DONE, "info");
  if (state.frame === 0) return stay(`${NOT_STARTED} ${playerAsk(want)}`);
  if (action.type === "forward-delete") return stay("That is the other Delete key. Arpino’s Delete is marked “Backspace” on this keyboard.");
  if (action.elsewhere) return stay("This page uses the key positions of a US keyboard. Press the key in the place of the yellow one.");
  const name = action.type === "key" ? action.key.toUpperCase() : action.type === "space" ? "Space" : action.name;
  return stay(`Not ${name}. ${playerAsk(want)}`);
}

// One step of the playback: the next key, or on to the next example. `pressed`
// is the key the playback just pressed, for the drawn keyboard.
export function playerAuto(demos, state) {
  const want = playerWants(demos, state);
  if (want) return { state: { ...state, frame: state.frame + 1, note: null, rest: null }, pressed: want };
  return { state: { ...state, demo: (state.demo + 1) % demos.length, frame: 0, note: null, rest: null }, pressed: null };
}

// Jump straight to a frame: the key strip, the step cards, Back and Next.
// Back and Next stop at the ends of an example; Next example moves on.
export function playerJump(demos, state, demo, frame, playing = false) {
  const last = demos[demo].keys.length;
  return { demo, frame: Math.max(0, Math.min(last, frame)), playing, note: null, rest: null };
}

// The next example, from its first frame: Next example, and Return once an example is complete.
export const playerNextDemo = (demos, state) => ({ demo: (state.demo + 1) % demos.length, frame: 0, playing: false, note: null, rest: null });

// Which of an example's numbered steps is current: the step the next key belongs to.
export function playerStep(demos, state) {
  const want = playerWants(demos, state);
  return want ? want.step : demos[state.demo].steps + 1;
}
