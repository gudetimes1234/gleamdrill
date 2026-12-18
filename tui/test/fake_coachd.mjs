// A fake coach daemon for the tests and the live check, speaking coachd
// protocol v1 and computing nothing fancy: evidence is rating / 10, the score
// moves halfway to it, and help is round(10 * (1 - score)).
//
//   node test/fake_coachd.mjs [told-file]
//
// Every line it is sent is appended to `told-file`, for the tests to read.
// FAKE_COACHD_MUTE=1: never says ready (for the timeout).
// FAKE_COACHD_SCORE=0.7: every concept starts at that score (default 0).
// offer_followup: picks FAKE_COACHD_PICK if set ("null" for none), else the
// first eligible; its ask is FAKE_COACHD_ASK, or null.
// FAKE_COACHD_COACH=1: speaks v1.3 and runs the live coach as coachd does:
// coach_open starts GLEAMDRILL_COACH_CMD (through `sh -c`, stream-json both
// ways), coach_turn feeds it, its results come back as coach_reply, and its
// end as coach_status (an exit of its own is an error). Without it, the
// ready line is v1.2's (`history` only) and the TUI runs its own coach.
// history (v1.2): a point after each rated question, as the real daemon.

import { spawn } from "node:child_process";
import * as fs from "node:fs";
import * as readline from "node:readline";

const told = process.argv[2] ?? "";
const concepts = new Map();
const points = new Map();
const seen = new Set();

const start = Number(process.env.FAKE_COACHD_SCORE ?? 0) || 0;

const blank = () => ({
  score: start,
  help: Math.round(10 * (1 - start)),
  questions: 0,
  last_e: null,
  sessions: 0,
  in_session: false,
  session_score_start: 0,
  recent: [],
});

const stateOf = (id) => {
  if (!concepts.has(id)) concepts.set(id, blank());
  return concepts.get(id);
};

const say = (message) => process.stdout.write(JSON.stringify(message) + "\n");

const apply = (event) => {
  if (seen.has(event.id)) return false;
  seen.add(event.id);
  const s = stateOf(event.concept);
  let rated = false;
  switch (event.type) {
    case "session_started":
      s.sessions += 1;
      s.in_session = true;
      s.score = s.score * (0.5 + 0.5 * (event.r ?? 1));
      s.session_score_start = s.score;
      break;
    case "question_finished": {
      // As the real daemon: only rated questions count, and only they are
      // in `recent`.
      if (event.rating == null) break;
      const e = event.rating / 10;
      s.score = s.score + 0.5 * (e - s.score);
      s.questions += 1;
      s.last_e = e;
      rated = true;
      s.recent = [
        {
          stem: event.stem,
          rating: event.rating,
          e,
          runs_to_pass: event.runs_to_pass,
          asked_hints: event.asked_hints,
          followups: [],
          skipped: event.skipped,
        },
        ...s.recent,
      ].slice(0, 10);
      break;
    }
    case "session_ended":
      s.in_session = false;
      break;
  }
  s.help = Math.round(10 * (1 - s.score));
  if (rated) {
    if (!points.has(event.concept)) points.set(event.concept, []);
    points.get(event.concept).push({ at: event.at, score: s.score, help: s.help, questions: s.questions });
  }
  return true;
};

const coaching = process.env.FAKE_COACHD_COACH === "1";
const coaches = new Map();

const about = (c) => ({ req: c.req, concept: c.concept, stem: c.stem });

const closeCoach = (c, status, message) => {
  if (c.done) return;
  c.done = true;
  coaches.delete(c.req);
  try {
    c.child.stdin.end();
  } catch {}
  try {
    c.child.kill("SIGKILL");
  } catch {}
  say({ type: "coach_status", ...about(c), status, message });
};

const openCoach = (message) => {
  const c = { req: message.req, concept: message.concept, stem: message.stem, session: message.session, text: "", buffer: "", done: false };
  for (const other of [...coaches.values()]) {
    if (other.concept === c.concept && other.stem === c.stem && other.session === c.session) {
      closeCoach(other, "closed", "closed");
    }
  }
  const command = process.env.GLEAMDRILL_COACH_CMD ?? "";
  if (command === "") {
    say({ type: "coach_status", ...about(c), status: "error", message: "no coach command" });
    return;
  }
  c.child = spawn("/bin/sh", ["-c", "exec " + command], { stdio: ["pipe", "pipe", "ignore"] });
  c.child.stdin.on("error", () => {});
  coaches.set(c.req, c);
  say({ type: "coach_status", ...about(c), status: "open", message: "" });
  c.child.stdout.setEncoding("utf8");
  c.child.stdout.on("data", (chunk) => {
    c.buffer += chunk;
    let newline;
    while ((newline = c.buffer.indexOf("\n")) >= 0) {
      const line = c.buffer.slice(0, newline).trim();
      c.buffer = c.buffer.slice(newline + 1);
      let out;
      try {
        out = JSON.parse(line);
      } catch {
        continue;
      }
      if (out?.type === "assistant") {
        for (const part of out.message?.content ?? []) {
          if (part?.type === "text") c.text += part.text ?? "";
        }
      } else if (out?.type === "result" && !c.done) {
        const text = typeof out.result === "string" && out.result !== "" ? out.result : c.text;
        c.text = "";
        const error = out.is_error === true || out.subtype !== "success";
        say({ type: "coach_reply", ...about(c), text, error, line: null });
      }
    }
  });
  c.child.on("close", (code) => closeCoach(c, "error", `the coach exited with ${code}`));
};

const killCoaches = () => {
  for (const c of [...coaches.values()]) {
    c.done = true;
    try {
      c.child.kill("SIGKILL");
    } catch {}
  }
};

if (process.env.FAKE_COACHD_MUTE !== "1") {
  say(
    coaching
      ? { type: "ready", protocol: 1, version: "1.3", capabilities: ["history", "coach"] }
      : { type: "ready", protocol: 1, version: "1.2", capabilities: ["history"] },
  );
}

const input = readline.createInterface({ input: process.stdin });
input.on("line", (line) => {
  if (told) fs.appendFileSync(told, line + "\n");
  let message;
  try {
    message = JSON.parse(line);
  } catch {
    return;
  }
  if (message.op === "get") {
    say({ type: "state", concept: message.concept, req: message.req, state: stateOf(message.concept) });
  } else if (message.op === "append" && message.event) {
    if (apply(message.event)) {
      say({ type: "state", concept: message.event.concept, req: null, state: stateOf(message.event.concept) });
    }
  } else if (message.op === "history") {
    say({ type: "history", req: message.req, concept: message.concept, points: points.get(message.concept) ?? [] });
  } else if (message.op === "offer_followup") {
    const ids = (message.eligible ?? []).map((e) => (typeof e === "string" ? e : e.id));
    const wanted = process.env.FAKE_COACHD_PICK ?? "";
    const pick = wanted === "null" ? null : wanted !== "" ? wanted : ids[0] ?? null;
    const ask = process.env.FAKE_COACHD_ASK || null;
    say({ type: "followup", req: message.req, pick, ask: pick ? ask : null, source: "default" });
  } else if (message.op === "coach_open" && coaching) {
    openCoach(message);
  } else if (message.op === "coach_turn" && coaching) {
    const c = coaches.get(message.req);
    if (c) {
      c.child.stdin.write(JSON.stringify({ type: "user", message: { role: "user", content: message.text } }) + "\n");
    } else {
      say({ type: "coach_status", req: message.req, concept: message.concept, stem: message.stem, status: "error", message: "no coach is open" });
    }
  } else if (message.op === "coach_close" && coaching) {
    const c = coaches.get(message.req);
    if (c) closeCoach(c, "closed", "closed");
  } else if (message.op === "quit") {
    killCoaches();
    process.exit(0);
  }
});
input.on("close", () => {
  killCoaches();
  process.exit(0);
});
