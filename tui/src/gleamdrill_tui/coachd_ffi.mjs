// The coach daemon's process (`coachd`, or GLEAMDRILL_COACHD_CMD): spoken to
// in JSON lines on its stdin, its lines read from its stdout. Nothing here
// waits: each stdout line goes to `onLine`, which posts it to the app's
// mailbox, and a process that dies says so through `onExit`.
//
// The protocol is the fixed contract in docs (coachd protocol v1); this
// file only moves lines. Parsing is `coachd.gleam`'s.

import { spawn } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { Ok, Error } from "../gleam.mjs";

const processes = new Map();
let nextId = 1;

/// Starts `program args` in `cwd`. `onLine(id, line)` gets each non-empty
/// stdout line; `onExit(id, code, stderrTail)` is called once it ends.
export function start(program, args, cwd, onLine, onExit) {
  const id = nextId++;
  let child;
  try {
    child = spawn(program, args.toArray(), {
      cwd: cwd === "" ? undefined : cwd,
      stdio: ["pipe", "pipe", "pipe"],
      env: { ...process.env },
    });
  } catch (error) {
    return new Error(String(error?.message ?? error));
  }
  // The daemon never keeps the app alive while it runs: the app's own loop
  // does that. On quitting, `stop` holds the app open until it has exited.
  child.unref();
  for (const stream of [child.stdin, child.stdout, child.stderr]) {
    try {
      stream?.unref?.();
    } catch {}
  }
  const entry = { child, stderr: "", buffer: "", alive: true, timer: null };
  processes.set(id, entry);
  child.stdin.on("error", () => {});
  child.stdout.setEncoding("utf8");
  child.stdout.on("data", (chunk) => {
    entry.buffer += chunk;
    let newline;
    while ((newline = entry.buffer.indexOf("\n")) >= 0) {
      const line = entry.buffer.slice(0, newline).trim();
      entry.buffer = entry.buffer.slice(newline + 1);
      if (line !== "") onLine(id, line);
    }
  });
  child.stderr.setEncoding("utf8");
  child.stderr.on("data", (chunk) => {
    entry.stderr = (entry.stderr + chunk).slice(-400);
  });
  let ended = false;
  const end = (code) => {
    if (ended) return;
    ended = true;
    entry.alive = false;
    if (entry.timer) clearTimeout(entry.timer);
    processes.delete(id);
    onExit(id, code ?? -1, entry.stderr.trim());
  };
  child.on("error", (error) => {
    entry.stderr = String(error?.message ?? error);
    end(-1);
  });
  child.on("close", (code) => end(code));
  return new Ok(id);
}

/// One line to its stdin. False when the process is gone.
export function send(id, line) {
  const entry = processes.get(id);
  if (!entry || !entry.alive) return false;
  try {
    entry.child.stdin.write(line + "\n");
    return true;
  } catch {
    return false;
  }
}

/// Asks it to quit (`{"op":"quit"}`, then end of input), so it flushes its
/// log, and holds the app open until it has: a SIGTERM after `graceMs`.
export function stop(id, graceMs) {
  const entry = processes.get(id);
  if (!entry || !entry.alive) return undefined;
  try {
    entry.child.stdin.write(JSON.stringify({ op: "quit" }) + "\n");
  } catch {}
  try {
    entry.child.stdin.end();
  } catch {}
  try {
    entry.child.ref();
  } catch {}
  entry.timer = setTimeout(() => {
    try {
      entry.child.kill("SIGTERM");
    } catch {}
  }, graceMs);
  return undefined;
}

/// Ends it now: for one that never said it was ready.
export function kill(id) {
  const entry = processes.get(id);
  if (!entry) return undefined;
  processes.delete(id);
  entry.alive = false;
  try {
    entry.child.stdin.end();
  } catch {}
  try {
    entry.child.kill("SIGKILL");
  } catch {}
  return undefined;
}

/// Adds a line to a file, making its folder. Errors are dropped.
export function appendLine(file, line) {
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.appendFileSync(file, line + "\n", { encoding: "utf8", mode: 0o600 });
  } catch {}
  return undefined;
}

/// The repository this app was built from: the nearest folder above this
/// module that holds `tui/gleam.toml` (the module sits in
/// `<repo>/tui/build/dev/javascript/gleamdrill_tui/gleamdrill_tui/`), else
/// the one above the working folder. "" when neither is found.
export function repoRoot() {
  const look = (from) => {
    let dir = from;
    for (let i = 0; i < 12; i++) {
      if (fs.existsSync(path.join(dir, "tui", "gleam.toml"))) return dir;
      const up = path.dirname(dir);
      if (up === dir) break;
      dir = up;
    }
    return "";
  };
  let here = "";
  try {
    here = look(path.dirname(fileURLToPath(import.meta.url)));
  } catch {}
  return here || look(process.cwd());
}

// Whatever happens to the app, the daemon is told to go: its input ends,
// which it reads as quit.
process.on("exit", () => {
  for (const entry of processes.values()) {
    try {
      entry.child.stdin.end();
    } catch {}
  }
});
