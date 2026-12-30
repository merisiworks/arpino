// Headless Chrome for the browser tests, driven over the DevTools protocol with
// Node's own WebSocket. Each browser-*.test.mjs file has its own Chrome, so Node
// runs the files at the same time. Nothing is fetched from the network.
// The tests are skipped when Chrome is not installed or SKIP_BROWSER=1.
// TUTORIAL_PAGE can point at another build of the page, to compare the two.
import { after, before } from "node:test";
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const CHROME = process.env.CHROME_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
export const PAGE = process.env.TUTORIAL_PAGE || fileURLToPath(new URL("../index.html", import.meta.url));
export const skip = process.env.SKIP_BROWSER === "1" || !existsSync(CHROME) ? "Chrome is not available" : false;
export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
// The first answer that is as wanted, or the last one after eight seconds. A slow computer needs more time than a fast one.
export async function until(read, isWanted) {
  for (let i = 0; i < 160; i++) {
    const answer = await read();
    if (isWanted(answer)) return answer;
    await sleep(50);
  }
  return read();
}

// A folder that is deleted after the tests.
export let dir;
let chrome, exited, devTools, port;
before(async () => {
  if (skip) return;
  dir = mkdtempSync(join(tmpdir(), "arpino-tutorial-browser-"));
  chrome = spawn(CHROME, ["--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check", "--hide-scrollbars",
    "--disable-background-networking", "--disable-component-update", "--disable-sync", "--metrics-recording-only",
    `--user-data-dir=${join(dir, "profile")}`, "--remote-debugging-port=0", "--window-size=1280,800", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
  exited = new Promise((resolve) => chrome.once("exit", resolve));
  devTools = await new Promise((resolve, reject) => {
    let text = "";
    const timer = setTimeout(() => reject(new Error("Chrome did not start")), 15000);
    chrome.stderr.on("data", (chunk) => {
      text += chunk;
      const match = text.match(/DevTools listening on (ws:\/\/127\.0\.0\.1:\d+\/\S+)/);
      if (match) { clearTimeout(timer); resolve(match[1]); }
    });
    exited.then(() => { clearTimeout(timer); reject(new Error("Chrome exited")); });
  });
  port = new URL(devTools).port;
});
after(async () => {
  if (chrome) {
    // Asked to close, Chrome ends its helper programs first. After a kill they can still write into the folder that is
    // deleted here.
    const patience = setTimeout(() => chrome.kill("SIGKILL"), devTools ? 10000 : 0);
    if (devTools) {
      const socket = new WebSocket(devTools);
      socket.onopen = () => socket.send(JSON.stringify({ id: 1, method: "Browser.close" }));
    }
    await exited;
    clearTimeout(patience);
    // A helper program can hold this pipe for 20 more seconds, and Node waits for it.
    chrome.stderr.destroy();
  }
  if (dir) rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
});

// One tab, with a small promise-based protocol client. The dark theme draws another keyboard than the light one, so
// the test chooses the theme, and not this computer.
export async function openTab(url, { reducedMotion = false, dark = false } = {}) {
  const target = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: "PUT" })).json();
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  let id = 0;
  const waiting = new Map(), events = [];
  socket.onmessage = (message) => {
    const data = JSON.parse(message.data);
    if (data.id && waiting.has(data.id)) {
      const { resolve, reject } = waiting.get(data.id);
      waiting.delete(data.id);
      if (data.error) reject(new Error(data.error.message)); else resolve(data.result);
    } else if (data.method) events.push(data);
  };
  const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
    const message = { id: ++id, method, params };
    if (sessionId) message.sessionId = sessionId;
    waiting.set(message.id, { resolve, reject });
    socket.send(JSON.stringify(message));
  });
  await send("Page.enable");
  await send("Runtime.enable");
  await send("Emulation.setEmulatedMedia", { features: [
    { name: "prefers-reduced-motion", value: reducedMotion ? "reduce" : "no-preference" },
    { name: "prefers-color-scheme", value: dark ? "dark" : "light" },
  ] });
  // A sandboxed frame runs in its own process; attach to it as well.
  await send("Target.setAutoAttach", { autoAttach: true, waitForDebuggerOnStart: false, flatten: true });
  await send("Page.navigate", { url });
  await until(() => events.some((event) => event.method === "Page.loadEventFired"), Boolean);
  await sleep(300);
  const evaluate = async (expression, sessionId) => {
    const result = await send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true }, sessionId);
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text);
    return result.result.value;
  };
  const CODES = { Shift: ["ShiftLeft", 16], Tab: ["Tab", 9], " ": ["Space", 32], Enter: ["Enter", 13], Escape: ["Escape", 27], Meta: ["MetaRight", 93] };
  const key = async (type, name, modifiers = 0) => {
    const [code, keyCode] = CODES[name] || [/^\d$/.test(name) ? `Digit${name}` : `Key${name.toUpperCase()}`, name.toUpperCase().charCodeAt(0)];
    const text = type === "keyDown" && name.length === 1 && !(modifiers & ~8) ? (modifiers & 8 ? name.toUpperCase() : name) : undefined;
    await send("Input.dispatchKeyEvent", { type: text ? "keyDown" : type === "keyDown" ? "rawKeyDown" : type, key: name === "Meta" ? "Meta" : name, code, windowsVirtualKeyCode: keyCode, modifiers, ...(text ? { text } : {}), ...(name === "Meta" ? { location: 2 } : {}) });
  };
  // Command has its own flag while it is down.
  const tap = async (name, modifiers = 0) => { await key("keyDown", name, name === "Meta" ? 4 : modifiers); await key("keyUp", name, modifiers); };
  const click = async (selector) => {
    const box = await evaluate(`(() => { const el = document.querySelector(${JSON.stringify(selector)}); el.scrollIntoView({ block: "center" }); const r = el.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
    for (const type of ["mousePressed", "mouseReleased"]) await send("Input.dispatchMouseEvent", { type, x: box[0], y: box[1], button: "left", clickCount: 1 });
  };
  const resize = async (width, height) => {
    await send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false });
    await until(() => evaluate("[innerWidth, innerHeight].join()"), (now) => now === [width, height].join());
  };
  const close = async () => { socket.close(); await fetch(`http://127.0.0.1:${port}/json/close/${target.id}`); };
  return { send, evaluate, key, tap, click, resize, close, events };
}
export const pageUrl = () => pathToFileURL(PAGE).href;
// What has focus, as a person would name it.
export const focusName = `(() => { const el = document.activeElement; if (!el || el === document.body) return "body"; return (el.getAttribute("aria-label") || el.textContent || el.tagName).trim().replace(/\\s+/g, " ").slice(0, 40); })()`;

// The example and its frame, and the sentence below the picture.
export const sx = (tab) => tab.evaluate("document.body.dataset.sx");
export const say = (tab) => tab.evaluate(`document.querySelector("[data-sx-say]").textContent`);
