// A terminal inside a pane: a child on a pseudo-terminal (node-pty) whose
// output an off-screen terminal (@xterm/headless) reads, so the drill's code
// pane can draw what an editor like nvim draws, cell by cell.
//
// Both are loaded here, once, when the app starts. Where they can't be (no
// build of node-pty, as on Termux, or GLEAMDRILL_NO_PTY=1), `available` is
// false and `e` hands the whole terminal to the editor as before.

import { Ok, Error, toList } from "../gleam.mjs";

let ptyLib;
let Terminal;
let loadError = "GLEAMDRILL_NO_PTY is set";

if (process.env.GLEAMDRILL_NO_PTY !== "1") {
  try {
    ptyLib = await import("node-pty");
    if (typeof ptyLib.spawn !== "function") ptyLib = ptyLib.default;
    const xterm = await import("@xterm/headless");
    Terminal = xterm.Terminal ?? xterm.default?.Terminal;
    if (typeof ptyLib?.spawn !== "function" || Terminal === undefined) {
      throw new globalThis.Error("node-pty or @xterm/headless has no exports");
    }
  } catch (error) {
    loadError = String(error?.message ?? error);
    ptyLib = undefined;
    Terminal = undefined;
  }
}

// A key typed as the editor exits reaches a closed terminal, and node-pty
// says so on stderr, which would land on top of the app's screen. That one
// message is dropped; the key had nowhere to go anyway.
const consoleError = console.error;
console.error = (...args) => {
  if (args[0] === "Unhandled pty write error") return;
  consoleError(...args);
};

export function available() {
  // Asked each time, so the setting can be changed while the app runs (the
  // tests do).
  return (
    ptyLib !== undefined &&
    Terminal !== undefined &&
    process.env.GLEAMDRILL_NO_PTY !== "1"
  );
}

export function unavailableReason() {
  return available() ? "" : loadError;
}

// --- the sessions ------------------------------------------------------------

const sessions = new Map();
let nextId = 1;

/// Starts `program args` on a pseudo-terminal `cols` by `rows`. `onExit` is
/// called with the session's id and the exit code once the child is gone.
export function spawn(program, args, cwd, cols, rows, colours, onExit) {
  if (!available()) return new Error(loadError);
  cols = Math.max(1, cols);
  rows = Math.max(1, rows);
  const id = nextId++;
  let proc;
  try {
    proc = ptyLib.spawn(program, args.toArray(), {
      name: "xterm-256color",
      cols,
      rows,
      cwd,
      // The user's own environment, so their editor's config loads.
      env: { ...process.env, TERM: "xterm-256color" },
    });
  } catch (error) {
    return new Error(String(error?.message ?? error));
  }
  const term = new Terminal({ cols, rows, allowProposedApi: true, scrollback: 0 });
  const session = { proc, term, cols, rows, dirty: true, exited: false };
  sessions.set(id, session);
  proc.onData((data) => {
    term.write(data, () => {
      session.dirty = true;
    });
  });
  // What the terminal answers to the child's queries (the cursor position,
  // the device attributes): nvim waits on some of them.
  term.onData((data) => {
    if (!session.exited) proc.write(data);
  });
  // The colours asked for by OSC 10 / 11 (nvim asks for the background to
  // pick a dark or light scheme): the theme's, `rgb:rrrr/gggg/bbbb`.
  const [foreground, background] = colours;
  const answer = (code, rgb) => (data) => {
    if (data === "?" && !session.exited) {
      proc.write(`\x1b]${code};rgb:${rgb}\x1b\\`);
    }
    return true;
  };
  term.parser.registerOscHandler(10, answer(10, foreground));
  term.parser.registerOscHandler(11, answer(11, background));
  proc.onExit(({ exitCode }) => {
    session.exited = true;
    session.dirty = true;
    onExit(id, exitCode ?? 0);
  });
  return new Ok(id);
}

export function write(id, data) {
  const session = sessions.get(id);
  if (session && !session.exited && data !== "") session.proc.write(data);
  return undefined;
}

/// A key, as `term_keys` spells it. The arrows follow the cursor-key mode
/// the child asked for, as a real terminal's do.
export function sendKey(id, data) {
  const session = sessions.get(id);
  if (!session || session.exited || data === "") return undefined;
  if (session.term.modes.applicationCursorKeysMode) {
    data = data.replace(/^\x1b\[([ABCDHF])$/, "\x1bO$1");
  }
  session.proc.write(data);
  return undefined;
}

/// Pasted text: bracketed when the child asked for that, with line breaks
/// as a terminal sends them.
export function paste(id, text) {
  const session = sessions.get(id);
  if (!session || session.exited) return undefined;
  const body = text.replace(/\r?\n/g, "\r");
  session.proc.write(
    session.term.modes.bracketedPasteMode ? `\x1b[200~${body}\x1b[201~` : body,
  );
  return undefined;
}

/// Makes the session `cols` by `rows`; nothing if it is already.
export function resize(id, cols, rows) {
  const session = sessions.get(id);
  cols = Math.max(1, cols);
  rows = Math.max(1, rows);
  if (!session || (session.cols === cols && session.rows === rows)) return undefined;
  session.cols = cols;
  session.rows = rows;
  session.term.resize(cols, rows);
  session.dirty = true;
  if (!session.exited) {
    try {
      session.proc.resize(cols, rows);
    } catch {}
  }
  return undefined;
}

/// Ends the child, if it still runs, and forgets the session.
export function kill(id) {
  const session = sessions.get(id);
  if (!session) return undefined;
  sessions.delete(id);
  if (!session.exited) {
    session.exited = true;
    try {
      session.proc.kill("SIGHUP");
    } catch {}
  }
  try {
    session.term.dispose();
  } catch {}
  return undefined;
}

/// Whether anything was drawn since the last time this was asked.
export function takeDirty(id) {
  const session = sessions.get(id);
  if (!session || !session.dirty) return false;
  session.dirty = false;
  return true;
}

export function isLive(id) {
  const session = sessions.get(id);
  return session !== undefined && !session.exited;
}

// --- reading the screen ------------------------------------------------------

// Colours as one number: -1 the terminal's default, 0..255 the palette, and
// 0x1000000 + rgb for true colour.
const RGB = 0x1000000;

function fgOf(cell) {
  if (cell.isFgRGB()) return RGB + cell.getFgColor();
  if (cell.isFgPalette()) return cell.getFgColor();
  return -1;
}

function bgOf(cell) {
  if (cell.isBgRGB()) return RGB + cell.getBgColor();
  if (cell.isBgPalette()) return cell.getBgColor();
  return -1;
}

/// The visible rows, as runs of text in one look: `[text, fg, bg, flags]`,
/// flags 1 bold, 2 italic, 4 underline, 8 inverse, 16 dim, 32 struck,
/// 64 invisible. Then the cursor: `[x, y, visible]`.
export function snapshot(id) {
  const session = sessions.get(id);
  if (!session) return [toList([]), 0, 0, false];
  const { term } = session;
  const buf = term.buffer.active;
  const rows = [];
  const cell = buf.getNullCell();
  for (let y = 0; y < term.rows; y++) {
    const line = buf.getLine(buf.viewportY + y);
    const runs = [];
    let text = "";
    let look = "";
    let fg = -1;
    let bg = -1;
    let flags = 0;
    if (line) {
      for (let x = 0; x < term.cols; x++) {
        line.getCell(x, cell);
        const width = cell.getWidth();
        // The second half of a wide character: drawn with the first.
        if (width === 0) continue;
        const f = fgOf(cell);
        const b = bgOf(cell);
        const fl =
          (cell.isBold() ? 1 : 0) |
          (cell.isItalic() ? 2 : 0) |
          (cell.isUnderline() ? 4 : 0) |
          (cell.isInverse() ? 8 : 0) |
          (cell.isDim() ? 16 : 0) |
          (cell.isStrikethrough() ? 32 : 0) |
          (cell.isInvisible() ? 64 : 0);
        const key = `${f},${b},${fl}`;
        if (key !== look && text !== "") {
          runs.push([text, fg, bg, flags]);
          text = "";
        }
        look = key;
        fg = f;
        bg = b;
        flags = fl;
        text += cell.getChars() || " ";
      }
    }
    if (text !== "") runs.push([text, fg, bg, flags]);
    rows.push(toList(runs));
  }
  const hidden = term._core?.coreService?.isCursorHidden ?? false;
  return [toList(rows), buf.cursorX, buf.cursorY, !hidden && !session.exited];
}

// Whatever happens to the app, its children go with it.
process.on("exit", () => {
  for (const id of [...sessions.keys()]) kill(id);
});
