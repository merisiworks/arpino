// Pure model of Fig 1. The force of a key press passes down a chain of pins and
// stops at the first shut gate. The app has more checks than these three; the
// figure shows the three a person can reason about.
//
// A press is a gesture: it starts (the cap goes down), then it completes, or
// it is cancelled. Only a completed press is a test, and only a test with all
// three gates open counts a simulated click. `result` keeps what the last
// test did until the next deliberate action: "click", or the index of the gate
// that stopped it.

export const GATES = [
  { id: "pointer", title: "Pointer Actions", open: "On in this example", shut: "Off in this example" },
  { id: "permission", title: "macOS permission", open: "Allowed", shut: "Not allowed in System Settings" },
  { id: "target", title: "Control still there", open: "Same control, same place", shut: "Changed, moved or covered" },
];

// Gate 1 starts shut in this first-use example.
export const interlockInitial = () => ({ open: [false, true, true], clicks: 0, pressed: false, result: null });

export const firstShut = (open) => {
  const index = open.indexOf(false);
  return index < 0 ? null : index;
};

export function toggleGate(state, index) {
  if (state.pressed) return state;
  const open = state.open.slice();
  open[index] = !open[index];
  return { ...state, open, result: null };
}

// The cap goes down. Nothing is counted yet.
export function pressKey(state) {
  if (state.pressed) return state;
  return { ...state, pressed: true };
}

// The press completes: one test, and one simulated click only if every gate is open.
export function releaseKey(state) {
  if (!state.pressed) return state;
  const blocked = firstShut(state.open);
  return { ...state, pressed: false, result: blocked === null ? "click" : blocked, clicks: state.clicks + (blocked === null ? 1 : 0) };
}

// The press is abandoned (focus left, the pointer slid off): no test, no click.
export const cancelPress = (state) => (state.pressed ? { ...state, pressed: false } : state);

// One complete activation of the Test press button.
export const testPress = (state) => releaseKey(pressKey(state));

// Where the traveling pins stop while the cap is down: the first shut gate, or the contact.
export const pressStop = (state) => firstShut(state.open);

export function interlockReadout(state) {
  const shut = firstShut(state.open);
  if (shut === null) return `all open · clicks ${state.clicks}`;
  return `gate ${shut + 1} shut · clicks ${state.clicks}`;
}

const total = (state) => `Total clicks ${state.clicks}.`;
const gateName = (index) => `Gate ${index + 1}, ${GATES[index].title},`;

export function interlockMessage(state) {
  if (state.result === "click") return `One simulated click. ${total(state)}`;
  if (state.result !== null) return `${gateName(state.result)} is shut. No click. ${total(state)}`;
  const shut = firstShut(state.open);
  return shut === null ? "All gates are open. Choose Test press, or focus the drawing and tap Space." : `${gateName(shut)} is shut. A test press will stop there.`;
}
