// A keyed debounce used to coalesce editor keystrokes into one localStorage
// write, and to pace the drill clock.

const timers = new Map();

export function debounce(key, ms, callback) {
  clearTimeout(timers.get(key));
  timers.set(key, setTimeout(callback, ms));
}

// Drops a pending debounced call. A grade cancels the draft save queued by
// the keystroke before it, or the save would resurrect what the grade
// just deleted.
export function cancelDebounce(key) {
  clearTimeout(timers.get(key));
  timers.delete(key);
}

// Used to sample and order exam questions. Gleam has no stdlib randomness on
// the JavaScript target, and an exam that asks the same questions in the same
// order every sitting measures memory of the exam, not of the material.
export function randomInt(bound) {
  return bound <= 0 ? 0 : Math.floor(Math.random() * bound);
}

// Where the backend lives.
//
// Local development always wins, so a `make dev` session can never accidentally
// post reviews to production. The ports are named rather than the hostname
// alone because a container serving the built app on localhost is *not* a dev
// session and must not be redirected: :1234 is `make dev`, :4173 is
// `make serve-dist` and the browser suites.
//
// After that, a <meta name="gleamdrill-api"> tag wins if one is set, which is
// how a split-origin deployment points the app at a backend on another domain.
// Otherwise the backend is assumed to share this origin, reached through a
// reverse proxy at /api/* — see deploy/Caddyfile. That default is what lets the
// app be self-hosted on any domain with nothing baked into the artifact.
export function apiBase() {
  // No page at all: the unit tests, which build effects but never run them.
  if (!globalThis.location) return "";
  const { hostname, port, origin } = globalThis.location;
  const local = hostname === "localhost" || hostname === "127.0.0.1";
  if (local && (port === "1234" || port === "4173")) {
    return "http://127.0.0.1:1637";
  }
  const meta = document.querySelector('meta[name="gleamdrill-api"]')?.content;
  return meta || origin;
}

// Wall-clock milliseconds, for the review log's `duration_ms`. `Date.now` and
// not `performance.now`: the value is only ever used as a difference, and this
// one survives the page being backgrounded mid-drill.
export function nowMs() {
  return Date.now();
}

// Start of the current study day, as epoch seconds.
//
// The day rolls over at `dayStartHour` local time -- Anki's 4am rollover, so a
// late-night session counts toward the day it feels like rather than the one
// the clock says. Signed in, Postgres does this arithmetic; as a guest there
// is no server, and `Date` does local arithmetic that follows DST without
// shipping a timezone database.
export function studyDayStart(dayStartHour) {
  const now = new Date();
  const start = new Date(now);
  start.setHours(dayStartHour, 0, 0, 0);
  if (now.getTime() < start.getTime()) start.setDate(start.getDate() - 1);
  return Math.floor(start.getTime() / 1000);
}

// The current study day as an integer day number, used to key daily tallies.
//
// Derived from the local *calendar date* after shifting back by the rollover
// hour, not from `studyDayStart / 86400`. That division looks equivalent and
// is not: across a daylight-saving change two consecutive study days are
// 82800 or 90000 seconds apart, so the quotient can repeat or skip, and a
// streak would break twice a year. Consecutive local dates never do that.
export function studyDayIndex(dayStartHour) {
  const shifted = new Date(Date.now() - dayStartHour * 3600 * 1000);
  return Math.floor(
    Date.UTC(shifted.getFullYear(), shifted.getMonth(), shifted.getDate()) / 86400000,
  );
}

// `studyDayIndex` for a moment other than now: which study day a past
// review fell on, when a restored log has to be tallied by day again.
export function studyDayIndexAt(epochSeconds, dayStartHour) {
  const shifted = new Date(epochSeconds * 1000 - dayStartHour * 3600 * 1000);
  return Math.floor(
    Date.UTC(shifted.getFullYear(), shifted.getMonth(), shifted.getDate()) / 86400000,
  );
}

// Hands the browser a file to save. An anchor with a download attribute is
// the one way to do this without a permission prompt; the object URL is
// released once the click has been dispatched.
export function copyText(text) {
  navigator.clipboard?.writeText(text).catch(() => {});
}

export function downloadText(filename, text) {
  const url = URL.createObjectURL(new Blob([text], { type: "application/json" }));
  const anchor = document.createElement("a");
  anchor.href = url;
  anchor.download = filename;
  document.body.appendChild(anchor);
  anchor.click();
  anchor.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

// Opens the file picker and reads the chosen file as text. A hidden input
// created per call, so a cancelled picker leaves nothing behind; the
// callback is not invoked on cancel.
export function pickFile(callback) {
  const input = document.createElement("input");
  input.type = "file";
  input.accept = "application/json,.json";
  input.style.display = "none";
  input.addEventListener("change", () => {
    const file = input.files?.[0];
    input.remove();
    if (!file) return;
    file.text().then(callback, () => {});
  });
  document.body.appendChild(input);
  input.click();
}

// Registers assets/sw.js, which caches the shell and the runtimes for a
// guest sitting with no network. Not on the lustre dev server: its bundle
// changes on every save, and a worker in front of it only confuses that.
export function registerServiceWorker() {
  if (!("serviceWorker" in navigator)) return;
  if (location.port === "1234") return;
  navigator.serviceWorker.register("/sw.js").catch(() => {});
}

// Asks the worker to fetch every runtime file it knows, reporting progress
// as (done, total, finished) and a final `false` on a failed fetch.
export function warmRuntimeCache(callback) {
  if (!("serviceWorker" in navigator)) {
    callback(false, 0, 0, true);
    return;
  }
  navigator.serviceWorker.ready.then((registration) => {
    const listener = (event) => {
      if (event.data?.type !== "warm") return;
      callback(event.data.ok, event.data.done, event.data.total, !!event.data.finished || !event.data.ok);
      if (event.data.finished || !event.data.ok) {
        navigator.serviceWorker.removeEventListener("message", listener);
      }
    };
    navigator.serviceWorker.addEventListener("message", listener);
    registration.active?.postMessage({ type: "warm" });
  });
}

// How much the runtime cache holds, in bytes, from the sizes of its
// entries. Zero when the Cache API is unavailable.
export function runtimeCacheSize(callback) {
  if (!("caches" in self)) {
    callback(0);
    return;
  }
  caches
    .open("gleamdrill-runtime")
    .then(async (cache) => {
      let total = 0;
      for (const request of await cache.keys()) {
        const response = await cache.match(request);
        const blob = response && (await response.blob());
        total += blob ? blob.size : 0;
      }
      callback(total);
    })
    .catch(() => callback(0));
}

// The browser's IANA zone, e.g. "America/New_York". Sent at signup so the
// account's study day rolls over where the user actually is.
export function timeZone() {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone ?? "UTC";
  } catch {
    return "UTC";
  }
}

// The document-level key listener behind the TUI bindings.
//
// Every keydown is classified by where it landed before the app sees it:
//   "editor"  — inside <gleam-editor>. Its vim/emacs keymaps own the keyboard;
//               the app intercepts nothing here except Ctrl+Enter (run).
//   "input"   — search or a form field. Only Escape (blur) is meaningful.
//   "control" — a focused button or link. Native activation wins; the app
//               stays out entirely, or Tab-navigation would break.
//   "none"    — the app owns the key.
//
// preventDefault must be decided synchronously, so the handled-key set lives
// here rather than in Gleam: Space would scroll the page, "/" opens quick-find
// in Firefox, and the browser must not see either when the app is handling it.
// "m" and "i"/"e" move focus into a text field; without preventDefault the
// same keystroke would also be typed into it.
const APP_KEYS = new Set([
  "j", "k", "h", "l", "g", "G", "x", "a", "c", "d", "s", "n", "r", "b", "t",
  "i", "e", "m", "z", ",", "?", "/", "1", "2", "3", "4", "Enter", " ",
  "v", "[", "]", "{", "}",
]);

function editingOf(event) {
  const path = event.composedPath();
  const target = path[0];
  const tag = target?.tagName;
  if (path.some((el) => el?.tagName === "GLEAM-EDITOR")) return "editor";
  if (tag === "INPUT" || tag === "TEXTAREA" || target?.isContentEditable)
    return "input";
  if (tag === "BUTTON" || tag === "A" || tag === "SUMMARY") return "control";
  return "none";
}

// tmux's prefix. Ctrl+b, and the key after it, are taken in the capture
// phase, before CodeMirror's keymaps (emacs binds Ctrl-b) or the browser
// (Firefox's bookmarks sidebar) can act on either, so the prefix works from
// anywhere, the editor included. The key after it reaches the app as if
// nothing had focus. Ctrl+b twice is tmux's send-prefix: the second goes on
// to the editor as an ordinary Ctrl+b.
const MODIFIERS = new Set(["Shift", "Control", "Alt", "Meta"]);
const sentPrefix = new WeakSet();
let prefixArmed = false;

function isPrefix(event) {
  return event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey
    && event.key === "b";
}

function sendPrefix(event) {
  const content = event.composedPath()
    .find((el) => el?.tagName === "GLEAM-EDITOR")
    ?.querySelector(".cm-content");
  if (!content) return;
  const again = new KeyboardEvent("keydown", {
    key: "b", code: "KeyB", ctrlKey: true, bubbles: true, cancelable: true,
  });
  sentPrefix.add(again);
  content.dispatchEvent(again);
}

export function onKey(callback) {
  document.addEventListener("keydown", (event) => {
    if (sentPrefix.has(event) || MODIFIERS.has(event.key)) return;
    if (!prefixArmed && !isPrefix(event)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    const editing = editingOf(event);
    if (!prefixArmed) {
      prefixArmed = true;
      callback("b", true, false, editing);
      return;
    }
    prefixArmed = false;
    if (isPrefix(event) && editing === "editor") sendPrefix(event);
    callback(event.key, event.ctrlKey || event.metaKey, event.shiftKey, "none");
  }, true);

  document.addEventListener("keydown", (event) => {
    if (sentPrefix.has(event)) return;
    const editing = editingOf(event);
    const ctrl = event.ctrlKey || event.metaKey;
    if (editing === "editor") {
      if (ctrl && event.key === "Enter") event.preventDefault();
      else return; // the editor's own keymaps own everything else
    } else if (editing === "none" && !ctrl && APP_KEYS.has(event.key)) {
      event.preventDefault();
    }

    callback(event.key, ctrl, event.shiftKey, editing);
  });
}

// A sideways swipe, for the drill's panels on a touch screen. Only a
// deliberate one: far enough, mostly sideways, quick, and not one that began
// where a sideways drag already means something -- a long line of code, a
// solution's <pre>, anything that scrolls sideways. A swipe left (finger
// moving left) brings the panel on the right in, as a phone's pages do.
export function onSwipe(callback) {
  let start = null;
  document.addEventListener("touchstart", (event) => {
    if (event.touches.length !== 1) { start = null; return; }
    const touch = event.touches[0];
    start = { x: touch.clientX, y: touch.clientY, at: Date.now(), path: event.composedPath() };
  }, { passive: true });
  document.addEventListener("touchend", (event) => {
    if (!start) return;
    const touch = event.changedTouches[0];
    const dx = touch.clientX - start.x;
    const dy = touch.clientY - start.y;
    const quick = Date.now() - start.at < 700;
    const scrollsSideways = start.path.some((el) =>
      el instanceof Element
        && el.scrollWidth > el.clientWidth + 1
        && ["auto", "scroll"].includes(getComputedStyle(el).overflowX));
    start = null;
    if (quick && !scrollsSideways && Math.abs(dx) >= 70 && Math.abs(dx) >= 2 * Math.abs(dy))
      callback(dx < 0 ? 1 : -1);
  }, { passive: true });
}

export function focusElement(selector) {
  document.querySelector(selector)?.focus();
}

export function blurActive() {
  document.activeElement?.blur();
}

// Keeps the TUI cursor on screen as j/k walks a pane list.
export function scrollIntoViewById(id) {
  document.getElementById(id)?.scrollIntoView({ block: "nearest" });
}

// Query-string escaping for the history endpoint: the problem key is three
// free-text fields ("Arrays & Hashing" included).
export function uriEncode(value) {
  return encodeURIComponent(value);
}
