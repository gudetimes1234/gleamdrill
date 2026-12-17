# coachd: the coach daemon

Status: M2 built (2026-12-17), tsk T411. The judge (M3) is not built yet.

## What it is

A small Erlang program, written in Gleam, that keeps the learner's
understanding of each concept. The TUI starts it and talks to it in JSON
lines over stdin and stdout. It is built on
[waggle](https://hex.pm/packages/waggle): one waggle run per concept id,
in a hive whose logs are files.

- **The log is the truth.** Every event the TUI sends goes into its
  concept's log (`coachd/runs/`), synced to disk before it is applied. The
  state (score, help level, recent questions) is folded from the log by a
  pure `apply`; nothing else is stored.
- **`apply` is pure** (`coachd/src/coachd/state.gleam`): no clock, files or
  models. It skips event ids it has seen and ignores events it can't read,
  so replaying a log always gives the same state.
- **Score and help** follow §3 of the coach plan
  (`coachd/src/coachd/understanding.gleam`): performance `p`, evidence `e`
  capped at `p + 0.3` and moved by follow-up outcomes, `U ← U + α(e − U)`
  (α .5 for a concept's first 3 questions, then .3), forgetting
  `U·(0.5 + 0.5r)` at session start, a help target of `round(10(1 − U))`
  that help backs off toward by at most 2 a question and returns to fast
  (target + 2) after a slip. At session start help also rises to the target
  of the decayed score if that is higher.
- **Memory pages** (`memory/<concept>.md`) are written by a subscriber
  process after every applied event, never by `apply`.
- **The TUI keeps working without it.** If the daemon is off or dies, the TUI
  writes events to `coachd/pending.jsonl`, and the daemon appends them on its
  next start.

## Protocol v1

The contract between the TUI and the daemon, fixed. Changes need the
coordinator's OK.

Transport: the TUI spawns the daemon; one JSON object per line on stdin (TUI → daemon)
and stdout (daemon → TUI). stderr is free-form logs (the TUI ignores it). UTF-8.
The daemon never blocks reading stdin on a model call.

### Start

daemon → `{"type":"ready","protocol":1}` once its hive is up.

### TUI → daemon

1. `{"op":"append","event":EVENT}`: fire and forget. The daemon folds it into the
   concept's waggle run (`hive.append(event.concept, event)`).
2. `{"op":"get","req":"r12","concept":"binary-search"}` → a `state` line with the same `req`.
3. `{"op":"offer_followup","req":"r13","concept":"…","stem":"cbs05_finish_min_rotated",
   "eligible":["log-n"],"code":"…","variants":[{"label":"…","complexity":"O(log n)"}],
   "help":6,"score":0.52}` → a `followup` line with the same `req`.
   v1 (M2): answers at once with the first eligible id, `"source":"default"`.
   M3: may ask the judge (Sonnet, ≤15 s), `"source":"judge"`; falls back to default.
4. `{"op":"quit"}`: flush and exit 0. (EOF on stdin means the same.)

### EVENT (every event)

Common fields: `id` (string, unique; TUI makes it: `<session>-<n>`), `concept`,
`session` (string), `at` (unix ms, read by the TUI when the event is made), `type`.

| type | extra fields |
|---|---|
| `session_started` | `r` (float 0..1, FSRS retrievability now; 1.0 if no card) |
| `question_started` | `stem`, `help` (int 0..10, the help level shown) |
| `ran` | `stem`, `passed` (bool), `failing` (int), `followup` (string id or null) |
| `hint` | `stem`, `asked` (bool; true only for the `c` key) |
| `help_nudged` | `stem`, `delta` (int, +1/-1) |
| `followup_offered` | `stem`, `followup` |
| `followup_outcome` | `stem`, `followup`, `outcome` (`met_already`/`passed`/`failed`/`declined`) |
| `question_finished` | `stem`, `rating` (int 0..10 or null), `runs_to_pass` (int or null), `runs_total`, `asked_hints`, `auto_hints`, `seconds`, `skipped` (bool) |
| `judge_said` | `stem`, `approach`, `note` (≤200 chars) (written by the daemon itself, M3) |
| `session_ended` | `fsrs_rating` (1..4), `due_at` (unix ms) |

Unknown types and unknown fields are ignored (never crash). Repeated `id`s are skipped.

### daemon → TUI

- `{"type":"state","concept":"…","req":"r12"|null,"state":STATE}`: in reply to `get`, and
  unprompted after every applied event (req null).
- `{"type":"followup","req":"r13","pick":"log-n"|null,"ask":"…"|null,"source":"default"|"judge"}`
- `{"type":"error","req":…|null,"message":"…"}`

STATE:
```json
{"score":0.44,"help":8,"questions":1,"last_e":0.88,"sessions":1,
 "in_session":true,"session_score_start":0.0,
 "recent":[{"stem":"…","rating":8,"e":0.88,"runs_to_pass":1,"asked_hints":0,
            "followups":[{"id":"log-n","outcome":"passed"}],"skipped":false}]}
```
`recent` holds the last 10 finished questions, newest first. `help` is the level to use
for the next question (nudges don't change it). `score` and `help` follow §3 of the plan
(forgetting applied on `session_started` with its `r`).

### Notes on the daemon's side

- Every `append` is applied in order per concept, and confirmed before the
  next line is read (see "How replay works"). An event that isn't an object
  with non-empty string `id` and `concept` gets an `error` line and is not
  logged; anything else is logged as sent (as JSON text), unknown fields and
  types included, and decoded again on every replay. So adding an event type
  or a field never breaks an old log.
- An unprompted `state` line comes after every applied event: every new id
  of a known type, including `question_started`, `ran` and `hint`, whose
  state lines look the same as the one before. Repeated ids and unknown
  types write no line.
- `last_e` is `0.0` before the first rated question. In `recent`,
  `runs_to_pass` is `null` for a question that never passed.
- A `question_finished` with `rating: null` (skipped with no run) changes
  nothing: no evidence, no entry in `recent`. One with a rating counts even
  when `skipped` is true (gave up after a run: `p = 0`), and `recent` shows
  `skipped: true`.
- Follow-up outcomes count toward the `question_finished` with the same
  `stem` that follows them; `question_started` clears any left over.
- Floats may arrive as integers (`"r":1`), as JavaScript writes them.

## Files

Under `$XDG_DATA_HOME/gleamdrill/` (default `~/.local/share/gleamdrill/`):

| Path | What | Written by |
|---|---|---|
| `coachd/runs/<id>.log` | One waggle log per concept, the file name the id in URL-safe base64. Each frame is a 4-byte length and the `term_to_binary` of the event's JSON text. | the daemon (waggle) |
| `coachd/pending.jsonl` | Events (one EVENT per line) kept while the daemon was off or dead. | the TUI; emptied by the daemon on start |
| `memory/<concept>.md` | The memory page: score, help, sessions and questions, the last 10 questions (stem, rating, `e`, runs to pass, asked hints, follow-up outcomes), notes from the judge, then `## My notes`. Rewritten whole (temp file and rename) after every applied event; `## My notes` and everything after it is kept byte for byte, and created empty if missing. | the daemon, and the learner (My notes) |

## Env

| Variable | Effect |
|---|---|
| `XDG_DATA_HOME` | Where the files above live (default `~/.local/share`). |
| `GLEAMDRILL_COACHD=0\|off\|false` | The TUI doesn't start the daemon. |
| `GLEAMDRILL_COACHD_CMD` | Shell command the TUI runs instead (tests: a fake). |
| `GLEAMDRILL_JUDGE_CMD` | M3: the command the daemon runs instead of `claude -p --model sonnet …`. |

## Building and running

```sh
make coachd     # = cd coachd && gleam export erlang-shipment
```

The TUI's default command is `<repo>/coachd/build/erlang-shipment/entrypoint.sh run`.
It works from any folder and needs only `erl` (OTP 27 or later, for the
`json` module) on `PATH`. From launch to the `ready` line takes about 0.2 s.

By hand, with a throwaway data folder:

```sh
export XDG_DATA_HOME=$(mktemp -d)
entry=coachd/build/erlang-shipment/entrypoint.sh

echo '{"op":"get","req":"r1","concept":"binary-search"}' | $entry run
# {"type":"ready","protocol":1}
# {"type":"state","concept":"binary-search","req":"r1","state":{"score":0.0,"help":10,...}}

printf '%s\n' \
  '{"op":"append","event":{"id":"s1-1","concept":"binary-search","session":"s1","at":1765900000000,"type":"session_started","r":1}}' \
  '{"op":"append","event":{"id":"s1-2","concept":"binary-search","session":"s1","at":1765900060000,"type":"question_finished","stem":"cbs01_fix_never_ends","rating":8,"runs_to_pass":1,"runs_total":1,"asked_hints":0,"auto_hints":0,"seconds":41,"skipped":false}}' \
  | $entry run
# ... {"type":"state",...,"req":null,"state":{"score":0.44,"help":8,"questions":1,...}}

cat "$XDG_DATA_HOME/gleamdrill/memory/binary-search.md"
```

EOF of stdin is the same as `{"op":"quit"}`: the daemon writes every state
line and memory page still owed, then exits 0. stderr carries logs only,
Erlang's crash and supervisor reports included.

## Tests

- `cd coachd && gleam test`: the pure score and help module (the worked
  example, forgetting with no card, slow back-off, fast return, the
  overconfidence cap, follow-up outcomes), `apply` (repeated ids, unknown
  events, skipped questions, `recent`), the protocol, the memory page (My
  notes kept byte for byte), and the daemon on a temporary folder: state
  lines, a killed run coming back with the same state, a second daemon
  replaying the log, pending events.
- `coachd/test/roundtrip.sh` (by hand, after `make coachd`): the real
  shipment over stdin and stdout in a throwaway `XDG_DATA_HOME`: a scripted
  session, a restart, `kill -9` mid-session, pending events, start-up time.

## How replay works

- The hive (`waggle/hive`) starts a concept's run the first time its id is
  woken: by an `append` or a `get`. The run reads the concept's whole log and
  folds every event through `apply` before it takes a message. A concept
  with no log starts at score 0, help 10.
- A run stops after 60 s with nothing to do, and the next op for its
  concept starts it again from the log. A run that crashes is restarted by
  the hive's supervisor and replays the same way; other concepts carry on.
- A restarted run has no subscribers, so the daemon checks the run's pid on
  every op and subscribes its scribe again when the pid has changed, before
  it appends.
- **Every append is confirmed.** `waggle.append` is a plain message: sent
  to a run that dies at that moment, it is lost. So after each append the
  daemon asks the same run for a snapshot, which answers only after the
  append was written and applied, and checks the event's id is in it (the
  ids of unknown events are recorded too, for this). If the run died or the
  id is missing, it wakes the run that replaced it and appends again, up to
  5 times; `apply` skips the id if the first try landed after all. Only
  then does it read the next line. Giving up writes an `error` line.
- **No state line is lost to a restart.** The confirmed state also goes to
  the scribe (`Settle`). The scribe writes a line and a page only when a
  state's count of applied events is higher than the last one it wrote, so
  the step from the subscription and the `Settle` write it once between
  them, and a step a dying run never sent is written from the `Settle`.
- The tests kill the run at random moments while 40 events are appended
  (`appends_survive_a_run_killed_at_any_moment_test`): every event lands
  once and gets one state line, in order.
- Each event is synced to its file before it is applied, so anything a state
  line has shown survives `kill -9` or the machine stopping. A frame cut short
  by a crash mid-write is skipped on read.
- Events are applied at most once: the state keeps every id it has applied,
  so `pending.jsonl` lines that reached the log already, or an event the TUI
  sends twice, change nothing.
- The memory pages are never read back, except their `## My notes` section:
  delete one and the next event writes it again from the state.

## Code

| Module | What |
|---|---|
| `coachd.gleam` | `main`: stdin reader process, the op loop, exit. |
| `coachd/daemon.gleam` | The hive, the scribe (subscriber: state lines and memory pages), ops, pending replay, flush. |
| `coachd/understanding.gleam` | §3: `p`, `e`, `U`, forgetting, help. Pure. |
| `coachd/state.gleam` | `init`, `apply`, STATE JSON. Pure. |
| `coachd/event.gleam` | EVENT decoding into a sum type with `Unknown`. |
| `coachd/protocol.gleam` | Op parsing, the lines the daemon writes. |
| `coachd/memory.gleam` | The memory page. |
| `coachd/followup.gleam` | `offer_followup`: v1's default pick, and where M3's judge goes (`waggle.background`, 15 s, `accept`). |
| `coachd_ffi.erl` | stdin and stdout lines, logger to stderr, `rescue`, halt. |
