// The coach's process: `claude -p` (or GLEAMDRILL_COACH_CMD) kept running,
// spoken to in stream-json lines on its stdin, its replies read from its
// stdout. Nothing here waits: a reply comes back through `onReply`, posted
// to the app's mailbox, and a process that dies says so through `onExit`.
//
// The child gets pipes, never the app's terminal: its stdin is ours to
// write, and its stderr is kept (the last few hundred bytes) to say why it
// died.
//
// When coachd runs the coach (protocol v1.3), there is no child here: a
// remote coach is an id like a local one, whose turns and close go to the
// daemon as lines (`coach.gleam` makes them), and whose replies come back as
// the daemon's lines, matched to the id by its `req`.

import { spawn } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { Ok, Error, toList } from "../gleam.mjs";

const processes = new Map();
let nextId = 1;

/// Remote coaches, by id: `{ req, question, turn(text, reason), close() }`.
const remotes = new Map();
/// Questions (`<concept>/<stem>/<session>`) whose remote coach hit an error:
/// their coach runs here from then on (the fallback).
const fellBackOn = new Set();

/// Starts `program args` in `cwd`. `onReply(id, text, isError)` is called
/// with each turn's final text; `onExit(id, code, stderrTail)` once it ends.
export function start(program, args, cwd, onReply, onExit) {
  const id = nextId++;
  let child;
  try {
    child = spawn(program, args.toArray(), {
      cwd,
      stdio: ["pipe", "pipe", "pipe"],
      env: { ...process.env },
    });
  } catch (error) {
    return new Error(String(error?.message ?? error));
  }
  // The coach never keeps the app alive: the app's own loop does that, and
  // once it ends, so does everything here.
  child.unref();
  for (const stream of [child.stdin, child.stdout, child.stderr]) {
    try {
      stream?.unref?.();
    } catch {}
  }
  const entry = { child, stderr: "", buffer: "", alive: true, text: "" };
  processes.set(id, entry);
  child.stdin.on("error", () => {});
  child.stdout.setEncoding("utf8");
  child.stdout.on("data", (chunk) => {
    entry.buffer += chunk;
    let newline;
    while ((newline = entry.buffer.indexOf("\n")) >= 0) {
      const line = entry.buffer.slice(0, newline).trim();
      entry.buffer = entry.buffer.slice(newline + 1);
      if (line === "") continue;
      let message;
      try {
        message = JSON.parse(line);
      } catch {
        continue;
      }
      if (message?.type === "assistant") {
        // The text of the turn so far, in case the result leaves it out.
        const parts = message.message?.content ?? [];
        for (const part of parts) {
          if (part?.type === "text" && typeof part.text === "string") {
            entry.text += part.text;
          }
        }
      } else if (message?.type === "result") {
        const text =
          typeof message.result === "string" && message.result !== ""
            ? message.result
            : entry.text;
        entry.text = "";
        const isError = message.is_error === true || message.subtype !== "success";
        onReply(id, text, isError);
      }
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

/// One user turn: to the daemon for a remote coach, else to the process.
export function sendTurn(id, text, reason) {
  const remote = remotes.get(id);
  if (remote) return remote.turn(text, reason) === true;
  return send(id, text);
}

/// One user turn, as a stream-json line. False when the process is gone.
export function send(id, text) {
  const entry = processes.get(id);
  if (!entry || !entry.alive) return false;
  const line = JSON.stringify({
    type: "user",
    message: { role: "user", content: text },
  });
  try {
    entry.child.stdin.write(line + "\n");
    return true;
  } catch {
    return false;
  }
}

/// Ends the process: its stdin closed, then a SIGTERM.
export function stop(id) {
  const remote = remotes.get(id);
  if (remote) {
    remotes.delete(id);
    try {
      remote.close();
    } catch {}
    return undefined;
  }
  const entry = processes.get(id);
  if (!entry) return undefined;
  processes.delete(id);
  entry.alive = false;
  try {
    entry.child.stdin.end();
  } catch {}
  try {
    entry.child.kill("SIGTERM");
  } catch {}
  return undefined;
}

export function isAlive(id) {
  return remotes.has(id) || processes.get(id)?.alive === true;
}

// --- remote coaches (coachd v1.3) ----------------------------------------------

/// A fresh id, from the same count as local processes'.
export function freshId() {
  return nextId++;
}

export function addRemote(id, req, question, turn, close) {
  remotes.set(id, { req, question, turn, close });
  return undefined;
}

function remoteByReq(req) {
  for (const [id, remote] of remotes) if (remote.req === req) return id;
  return undefined;
}

/// The id of the remote coach `req`, while it is open.
export function remoteId(req) {
  const id = remoteByReq(req);
  return id === undefined ? new Error(undefined) : new Ok(id);
}

/// The daemon says coach `req` is `closed` or hit an `error`: it is gone
/// (an error makes its question's coach run here from then on). Its id, if it
/// was open; an `open` status changes nothing.
export function remoteEnded(req, status) {
  if (status !== "closed" && status !== "error") return new Error(undefined);
  const id = remoteByReq(req);
  if (id === undefined) return new Error(undefined);
  const remote = remotes.get(id);
  remotes.delete(id);
  if (status === "error") fellBackOn.add(remote.question);
  return new Ok(id);
}

/// The daemon is gone: so is every remote coach. Their ids.
export function remotesGone() {
  const ids = [...remotes.keys()];
  remotes.clear();
  return toList(ids);
}

export function fellBack(question) {
  return fellBackOn.has(question);
}

// --- files --------------------------------------------------------------------

/// The file's modification time and size as one string, or "" when there is
/// no file: a cheap way to tell that it changed.
export function stamp(file) {
  try {
    const st = fs.statSync(file);
    return `${st.mtimeMs}:${st.size}`;
  } catch {
    return "";
  }
}

/// Adds a line to a file, making its folder. Errors are dropped: the record
/// is a nicety, never a reason to stop.
export function appendLine(file, line) {
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.appendFileSync(file, line + "\n", { encoding: "utf8", mode: 0o600 });
  } catch {}
  return undefined;
}

/// A short hash of the code (FNV-1a, 32 bits, hex): the record keeps this,
/// not the code.
export function hash(text) {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h.toString(16).padStart(8, "0");
}

// Whatever happens to the app, the coach goes with it.
process.on("exit", () => {
  for (const id of [...processes.keys()]) stop(id);
});
