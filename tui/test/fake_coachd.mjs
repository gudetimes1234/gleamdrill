// A fake coach daemon for the tests and the live check, speaking coachd
// protocol v1 and computing nothing fancy: evidence is rating / 10, the score
// moves halfway to it, and help is round(10 * (1 - score)).
//
//   node test/fake_coachd.mjs [told-file]
//
// Every line it is sent is appended to `told-file`, for the tests to read.
// FAKE_COACHD_MUTE=1: never says ready (for the timeout).

import * as fs from "node:fs";
import * as readline from "node:readline";

const told = process.argv[2] ?? "";
const concepts = new Map();
const seen = new Set();

const blank = () => ({
  score: 0,
  help: 10,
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
  return true;
};

if (process.env.FAKE_COACHD_MUTE !== "1") say({ type: "ready", protocol: 1 });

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
  } else if (message.op === "quit") {
    process.exit(0);
  }
});
input.on("close", () => process.exit(0));
