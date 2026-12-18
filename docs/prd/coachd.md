# coachd: the coach daemon

Status: M2 built (2026-12-17), tsk T411; the judge (M3) built the same day, tsk T412.
The live coach runs in the daemon (protocol v1.3, Phase 5 of `coach-next.md`), tsk T420.
On waggle 0.3 since T422 (see "What waggle does, what coachd does").

## What it is

A small Erlang program, written in Gleam, that keeps the learner's
understanding of each concept. The TUI starts it and talks to it in JSON
lines over stdin and stdout. It is built on
[waggle](https://hex.pm/packages/waggle) 0.3 (vendored in `vendor/waggle`
until it is on hex): one waggle run per concept id, in a hive whose logs
are files.

- **The log is the truth.** Every event the TUI sends goes into its
  concept's log (`coachd/runs/`), synced to disk before it is applied. The
  state (score, help level, recent questions) is folded from the log by a
  pure `apply`; nothing else is stored.
- **`apply` is pure** (`coachd/src/coachd/state.gleam`): no clock, files or
  models. It ignores events it can't read, so replaying a log always gives
  the same state. Events are deduplicated by id before `apply` (waggle).
- **Score and help** follow §3 of the coach plan
  (`coachd/src/coachd/understanding.gleam`): performance `p`, evidence `e`
  capped at `p + 0.3` and moved by follow-up outcomes, `U ← U + α(e − U)`
  (α .5 for a concept's first 3 questions, then .3), forgetting
  `U·(0.5 + 0.5r)` at session start, a help target of `round(10(1 − U))`
  that help backs off toward by at most 2 a question and returns to fast
  (target + 2) after a slip. At session start help also rises to the target
  of the decayed score if that is higher. The numbers live in one
  `understanding.Params` record; `apply` uses `default_params()`, and
  `coachd tune` replays logs with others.
- **Memory pages** (`memory/<concept>.md`) and the index across concepts
  (`memory/index.md`) are written by a projection (`hive.project_with`) after
  every applied event, never by `apply`.
- **The TUI keeps working without it.** If the daemon is off or dies, the TUI
  writes events to `coachd/pending.jsonl`, and the daemon appends them on its
  next start.

## Protocol v1

The contract between the TUI and the daemon, fixed. Changes need the
coordinator's OK. v1.1, v1.2 and v1.3 are additive: an old TUI never sends
what they add and can ignore what they add to its lines; the `ready` line
still says `"protocol":1` (an older TUI reads it as a whole number, so it
can't become `1.3`).

Transport: the TUI spawns the daemon; one JSON object per line on stdin (TUI → daemon)
and stdout (daemon → TUI). stderr is free-form logs (the TUI ignores it). UTF-8.
The daemon never blocks reading stdin on a model call.

### Start

daemon → `{"type":"ready","protocol":1}` once its hive is up.

**v1.3:** `{"type":"ready","protocol":1,"version":"1.3","capabilities":["history","coach"]}`.
`capabilities` names what the daemon does beyond v1: `history` (v1.2), and
`coach` (v1.3) only when it can run a coach (`GLEAMDRILL_COACH` isn't off,
and `GLEAMDRILL_COACH_CMD` is set or `claude` is on its PATH). A ready line
without `capabilities` is from an older daemon: no coach.

### TUI → daemon

1. `{"op":"append","event":EVENT}`: fire and forget. The daemon folds it into the
   concept's waggle run (`hive.append_with_id(event.concept, event, event_id:
   event.id)`: the TUI's id is waggle's event id).
2. `{"op":"get","req":"r12","concept":"binary-search"}` → a `state` line with the same `req`.
3. `{"op":"offer_followup","req":"r13","concept":"…","stem":"cbs05_finish_min_rotated",
   "eligible":["log-n"],"code":"…","variants":[{"label":"…","complexity":"O(log n)"}],
   "help":6,"score":0.52}` → a `followup` line with the same `req`.
   **v1.1 (M3):** each `eligible` item may be a string id OR an object
   `{"id":"log-n","kind":"faster","ask":"Can you do it in O(log n)?"}` (the TUI sends
   objects from M3 on; the daemon accepts both). Optional extra field `"memory"` is not
   sent: the daemon reads `memory/<concept>.md` itself.
   v1 (M2): answers at once with the first eligible id, `"source":"default"`.
   M3: may ask the judge (Sonnet, ≤15 s), `"source":"judge"`; falls back to default.
4. `{"op":"quit"}`: flush and exit 0. (EOF on stdin means the same.)
5. **v1.2:** `{"op":"history","req":"r1","concept":"binary-search"}` → a
   `history` line with the same `req`: the concept's score, help level and
   question count after each rated question, oldest first (Phase 2 of
   `docs/prd/coach-next.md`; the TUI's sparkline). Read from the concept's
   log (safe while its run writes) with `hive.events` and
   `waggle.steps_logged`, so no run is started. A point is a `question_finished` that raised `questions`; a
   repeated id, an unknown event or a question finished without a rating
   adds none. `at` is that event's own `at`.

6. **v1.3, the live coach** (see "The live coach" below), with `req` the
   TUI's name for one coach process (`c<n>`):
   - `{"op":"coach_open","req":"c7","concept":"binary-search","stem":"cbs01_fix_never_ends","session":"1797550893176","system":"…"}`:
     start the question's coach. `system` is the TUI's system prompt
     (`coach.system_prompt()`), so the prompt lives in one place; without it
     claude runs with none. A coach still open for the same concept, stem
     and session is closed first. Answered by `coach_status` `open`, or
     `error`.
   - `{"op":"coach_turn","req":"c7","concept":"…","stem":"…","text":"…","reason":"idle"|"run"|"asked"|"clarify"|"follow-up"}`:
     one turn, as the TUI wrote it. The coach is found by `req`, else the
     newest open one for the concept and stem; none open: `coach_status`
     `error`.
   - `{"op":"coach_close","req":"c7","concept":"…","stem":"…"}`: stop it
     (`coach_status` `closed`).

### EVENT (every event)

Common fields: `id` (string, unique; TUI makes it: `<session>-<n>`), `concept`,
`session` (string), `at` (unix ms, read by the TUI when the event is made), `type`.

| type | extra fields |
|---|---|
| `session_started` | `r` (float 0..1, FSRS retrievability now; 1.0 if no card) |
| `question_started` | `stem`, `help` (int 0..10, the help level shown) |
| `ran` | `stem`, `passed` (bool), `failing` (int), `followup` (string id or null); **v1.2:** `failing_cases` (list of the failing cases' labels, at most 20, each ≤120 chars; optional, `[]` when absent) |
| `hint` | `stem`, `asked` (bool; true only for the `c` key) |
| `help_nudged` | `stem`, `delta` (int, +1/-1) |
| `followup_offered` | `stem`, `followup` |
| `followup_outcome` | `stem`, `followup`, `outcome` (`met_already`/`passed`/`failed`/`declined`) |
| `question_finished` | `stem`, `rating` (int 0..10 or null), `runs_to_pass` (int or null), `runs_total`, `asked_hints`, `auto_hints`, `seconds`, `skipped` (bool) |
| `judge_said` | `stem`, `approach`, `note` (≤200 chars); from Phase 2 also `req`, `pick` (id or null), `ask` (string or null) (written by the daemon itself, M3) |
| `judge_failed` | `stem`, `req`, `pick` (the default), `why` (written by the daemon itself, Phase 2; `apply` ignores it) |
| `session_ended` | `fsrs_rating` (1..4), `due_at` (unix ms) |
| `coach_said` | **v1.2:** `stem`, `line` (int or null), `text` (≤300 chars): what the coach's strip showed on a concept's step (the TUI sends one per reply it shows, `silent` replies none) |
| `coach_repeated` | **v1.4:** `stem`, `line` (int or null), `text` (≤300 chars), `times` (int, 2 or more): the coach named the same issue `times` times in a row on the question (same line, a key word in common), so its next turn says REPEAT. Sent on concept steps and on track drills that count towards a concept. Moves neither score nor help; feeds the memory page's recurring mistakes. An older daemon ignores it. |

Unknown types and unknown fields are ignored (never crash). Repeated `id`s are skipped.

### daemon → TUI

- `{"type":"state","concept":"…","req":"r12"|null,"state":STATE}`: in reply to `get`, and
  unprompted after every applied event (req null).
- `{"type":"followup","req":"r13","pick":"log-n"|null,"ask":"…"|null,"source":"default"|"judge"}`
- `{"type":"error","req":…|null,"message":"…"}`
- **v1.2:** `{"type":"history","req":"r1","concept":"…","points":[{"at":1765900060000,"score":0.44,"help":8,"questions":1}, …]}`
- **v1.3:** `{"type":"coach_reply","req":"c7","concept":"…","stem":"…","text":"…","error":false,"line":12|null}`:
  the coach's answer to a turn, its text as claude's `result` gave it (the
  TUI reads it as it reads a local coach's), whether claude reported an
  error, and the line it names when the text reads as a JSON object with
  one.
- **v1.3:** `{"type":"coach_status","req":"c7","concept":"…","stem":"…","status":"open"|"closed"|"error","message":"…"}`:
  `open` once the process runs; `closed` when the TUI closed it, another
  `coach_open` for the question replaced it, or it lived past its time
  (`"timed out after 3600000 ms"`); `error` when it couldn't start or
  exited by itself (`"the coach exited with 3"`), or a turn found no coach.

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
  (waggle drops a repeated one before it is logged) of a known type, including `question_started`, `ran` and `hint`, whose
  state lines look the same as the one before. Repeated ids and unknown
  types write no line.
- A `get` reply comes after the state lines of every event appended
  before it.
- `last_e` is `0.0` before the first rated question. In `recent`,
  `runs_to_pass` is `null` for a question that never passed.
- A `question_finished` with `rating: null` (skipped with no run) changes
  nothing: no evidence, no entry in `recent`. One with a rating counts even
  when `skipped` is true (gave up after a run: `p = 0`), and `recent` shows
  `skipped: true`.
- Follow-up outcomes count toward the `question_finished` with the same
  `stem` that follows them; `question_started` clears any left over.
- Floats may arrive as integers (`"r":1`), as JavaScript writes them.
- v1.2's `failing_cases` and `coach_said` don't move the score or help:
  `apply` keeps, per concept, how many runs failed each case label and the
  last 20 things the coach said, for the memory page's recurring mistakes
  (Phase 3). STATE doesn't show them. A log from before v1.2 replays to the
  same state.
- Phase 3: `apply` also keeps, for `memory/index.md`, the `at` of the last
  `question_finished` (rated or not) and `session_ended`'s `due_at` (one
  without a `due_at` keeps the last). Neither moves the score or help, and
  STATE doesn't show them.

## The judge (M3)

On `offer_followup` with at least one eligible follow-up, and the judge on,
the daemon starts the judge as `waggle.background_with` work on the
concept's run (Phase 2 of `docs/prd/coach-next.md`) and goes back to
reading stdin. (An offer with no `concept` gets the default at once.) The
work:

1. Reads `memory/<concept>.md` (empty if missing).
2. Makes a fresh folder (`waggle/command.temp_dir`, under `$TMPDIR`), writes
   the turn to `turn.txt` and the system prompt to `system.txt` there, and
   runs the judge in it with `waggle/command`, its stdin from `turn.txt`
   (never the daemon's stdin). A
   `GLEAMDRILL_JUDGE_CMD` can read `system.txt` if it wants the prompt. The turn holds the stem, the concept, the
   score and help level, the learner's code with line numbers, the
   reference variants and their complexities, the eligible follow-ups (id,
   kind, authored ask) and the memory page.
3. Has 15 s (`GLEAMDRILL_JUDGE_TIMEOUT_MS`, waggle's `timeout`). When the
   time runs out, `waggle/command` kills the child, every process under it
   and its process group, and removes the folder.
4. Reads its stdout: `claude --output-format json`'s envelope with the
   answer in `result`, or the answer object on its own (a fake judge). The
   answer may sit in a code fence; the outermost `{…}` is read. It must be
   `{"pick": id|null, "approach": "...", "already_optimal": bool, "ask":
   "...", "note": "..."}`.
5. Accepts it only if the judge exited 0, the object parses, `pick` is null
   or one of the eligible ids, and `ask` is at most 200 characters. Then the
   reply is `source: "judge"` with its pick (a null pick is a valid answer:
   `pick: null`) and its ask (null when empty or with no pick). Anything
   else, the default: the first eligible id, `ask: null`, `source:
   "default"`.
6. Returns an event, which waggle appends to the concept's log (confirmed,
   and retried once on the run that replaced one that crashed). An accepted
   answer is a `judge_said` event; anything else (the time limit, a crash,
   an answer step 5 refuses) is a `judge_failed` event, waggle's
   `on_failure` writing the one for a timeout or a crash. Both carry the
   offer's `req`; their id and time are waggle's envelope's (before T422
   they had their own `id`, `judge-<req>-<unix ms>`, and `at`). The
   projection writes the `followup` reply from that event, after its state
   line, once per event:
   `judge_said` → `source: "judge"` with its `pick` and `ask`;
   `judge_failed` → the default. The memory page's "Notes from the judge"
   shows the last 5 `judge_said` notes (one with neither a note nor an
   approach adds none).
7. Logs the raw reply (cut to 4000 characters), the outcome and the time
   taken to stderr.

On `quit` or EOF, every judge still running is stopped (`hive.stop`): its
child and every process under it are killed, its folder is removed,
nothing is logged and its offer gets no reply. Then the daemon flushes and
exits.

The command (`waggle/command`, no shell; `GLEAMDRILL_JUDGE_CMD` runs with
`/bin/sh -c`):

```sh
claude -p --model sonnet --effort low --output-format json --tools "" \
  --strict-mcp-config --setting-sources "" --no-session-persistence \
  --disable-slash-commands --system-prompt "<judge prompt>"
```

The judge prompt (`judge.system_prompt()`) makes it an interview coach
deciding whether to grow the problem: work out the approach and complexity
of the code; never pick `faster` for code that is already optimal (nor
`recursion` / `tail-recursion` / `no-extra-space` for code that already is);
prefer basic review (null) when the memory page shows recent struggles; pick
at most one eligible id; reword the ask in an interviewer's voice in at most
200 characters; reply with only the JSON object. The ask may state the
target the follow-up requires ("in O(log n) time", "without extra space",
"recursively") but never name or hint at the technique ("binary search",
"two pointers", "halve", "use the sorted structure", "use the array's
structure"); the prompt has a good and a bad example. (The smoke reply
below, written before that rule, says "use the array's structure": the
kind of hint it now forbids.)

It only picks among follow-ups the TUI found eligible and words the ask.
Pass or fail is always decided by the tests.

A smoke run (2026-12-17, linear-scan code for `cbs05_finish_min_rotated`,
`log-n` eligible) answered in 2.8 s (1.7 s in the API):
`{"pick": "log-n", "approach": "Linear scan tracking the running minimum;
O(n) time, O(1) space. Ignores the sorted-rotated structure.",
"already_optimal": false, "ask": "Your scan visits every element. Can you
use the array's structure to find the minimum with far fewer comparisons,
say in logarithmic time?", "note": "..."}`.

## The live coach (v1.3, Phase 5)

The Haiku coach that watches a concept's step runs in the daemon when it
can, one process per question, so every turn and every reply is an event
in a log. The TUI still decides when the coach speaks and what a turn says
(`tui/src/gleamdrill_tui/coach.gleam`); the daemon only runs the process
and keeps the record. With the daemon off, older, or its coach failing, the
TUI runs the coach itself as before (see `coach.md`).

**One waggle run per question.** The coaches have a hive of their own,
logs in `coachd/coach/`, run id `<concept>/<stem>/<session>` (the session
is the TUI's, its start in ms). Not the concept's run, because:

- every turn carries the numbered code and the first one the memory page
  (up to 6 KB), which would make every replay of a concept's log (a run
  waking, the index at start-up, `history`, `tune`) read them all;
- a question's whole transcript is then one log, replayed on its own;
- the coach lives as long as its run's work, so closing it never touches
  the judge's work on the concept's run;
- the index and `history` list `coachd/runs/` only, so questions never
  show up as concepts.

The memory page's recurring mistakes keep coming from `coach_said`, which
the TUI sends for each reply it shows on either path, so the page is the
same whoever runs the coach.

**The process.** `coach_open` starts `waggle.background_with` work on the
question's run (`coachd/coach.gleam`):

1. It is a waggle worker (`waggle.start_worker`): turns reach it in its
   inbox (`waggle.send`), and it appends with `emit`. It makes a folder
   (`waggle/command.temp_dir`) with `system.txt` (the prompt, for a
   `GLEAMDRILL_COACH_CMD` that wants it) and starts the child there with
   `waggle/process` (stdin and stdout in lines). waggle removes the folder
   and kills the child, every process under it and its process group when
   the work ends, however it ends.
2. It emits `coach_opened` and writes `coach_status` `open`.
3. A turn: emitted as `coach_turn` (confirmed), then written to the child
   as a stream-json user line. stdout is read as the TUI reads it: an
   `assistant` message's text adds up, the `result` ends the turn (its text,
   or the text so far). The answer is emitted as `coach_reply`, then
   written as the `coach_reply` line.
4. `coach_close`: the child is killed, the folder removed, `coach_status`
   `closed` written, and the work returns `coach_closed`, which waggle
   appends. The child exiting by itself is the same with `error`.
5. The work's `timeout` (`GLEAMDRILL_COACH_TIMEOUT_MS`, default 1 h): the
   cleanups run, and `on_failure` writes `coach_status` `closed` ("timed
   out …") and returns `coach_closed`. A crash of the work: `error`.

`quit` or EOF: a coach told to close just before is let finish (up to 3 s,
`waggle.await`); then the coaches' hive is stopped (`hive.stop`), so every
other coach's child and folder go and nothing more is logged. Then the daemon flushes and exits.

The command, without `GLEAMDRILL_COACH_CMD` (the TUI's, with the prompt
from `coach_open`):

```sh
claude -p --model haiku --effort low --input-format stream-json \
  --output-format stream-json --verbose --tools "" --strict-mcp-config \
  --setting-sources "" --no-session-persistence --disable-slash-commands \
  --system-prompt "<the TUI's prompt>"
```

With `GLEAMDRILL_COACH_CMD`: `/bin/sh -c "exec <command>"`, as the TUI runs
it.

**The events** (in the question's log, as JSON text; `apply` is
`coachd/transcript.gleam`, which keeps every entry in order): every one
has `type`, `concept`, `stem`, `session` and the open's `req`, then the
fields below. Its id and time are the envelope's (before T422 each had an
`id`, `coach-<ms>-<n>`, and an `at` of its own, which a 0.2 log still
carries and replays with).

| type | extra fields |
|---|---|
| `coach_opened` | `command` (`claude` or `shell`) |
| `coach_turn` | `reason`, `text` (the turn as the coach was told it) |
| `coach_reply` | `text`, `line` (int or null), `error` (bool), `ms` (since the last turn went) |
| `coach_closed` | `why`, `error` (bool) |

**Reading it back.** `entrypoint.sh run transcript [--coach-dir DIR]`
lists every question with a coach log; `… run transcript
binary-search/cbs01_fix_never_ends/1797550893176` prints its transcript
(each entry with its time since the first, turns and replies indented).
Read-only, safe while a daemon runs.

## Tuning: `coachd tune` (Phase 2)

```sh
coachd/build/erlang-shipment/entrypoint.sh run tune [--runs-dir DIR] [key=value ...]
```

Replays every concept's log (`waggle.fold_logged` with an `apply` closed
over the candidate numbers) and prints, per concept, its rated questions and its
score and help now beside where they would have ended. Read-only: it reads
the log files and starts no run, so it is safe while a daemon runs. The
runs folder defaults to the daemon's. Keys, with their defaults: `run_cost`
0.15, `hint_cost` 0.1, `rating_weight` 0.6, `performance_weight` 0.4, `cap`
0.3, `alpha_fast` 0.5, `alpha_slow` 0.3, `fast_questions` 3,
`followup_gain` 0.15, `followup_loss` 0.05, `followup_floor` 0.6,
`help_max_drop` 2, `fast_return` 2, `slip` 0.2. A bad key or value prints
the usage on stderr and exits 2.

```
$ entrypoint.sh run tune alpha_slow=0.5 help_max_drop=3
candidate: alpha_slow=0.5 (was 0.3), help_max_drop=3 (was 2)

concept        questions  score now  score new   help now   help new
binary-search          4       0.65       0.57          6          6
linked-list            1       0.35       0.35          8          7
```

## Files

Under `$XDG_DATA_HOME/gleamdrill/` (default `~/.local/share/gleamdrill/`):

| Path | What | Written by |
|---|---|---|
| `coachd/runs/<id>.log` | One waggle log per concept, the file name the id in URL-safe base64. Each frame (waggle 0.3) holds the envelope (id, time, step) and the event's JSON text as UTF-8 bytes (`coachd/store.gleam`'s codec). Frames written by waggle 0.2 (the `term_to_binary` of the JSON text) are read through `disk.legacy`: their id and `at` come from the JSON, and only events 0.2 counted (string `id` and `concept`) get through. | the daemon (waggle) |
| `coachd/coach/<id>.log` | v1.3: one waggle log per question's coach, id `<concept>/<stem>/<session>` in URL-safe base64: its opens, turns, replies and closes. | the daemon (waggle) |
| `coachd/pending.jsonl` | Events (one EVENT per line) kept while the daemon was off or dead. | the TUI; emptied by the daemon on start |
| `memory/<concept>.md` | The memory page: score, help, sessions and questions, the last 10 questions (stem, rating, `e`, runs to pass, asked hints, follow-up outcomes), recurring mistakes (below), the last 5 notes from the judge, then `## My notes`. Rewritten whole (temp file and rename) after every applied event; `## My notes` and everything after it is kept byte for byte, and created empty if missing. | the daemon, and the learner (My notes) |
| `memory/index.md` | One table across every concept with a log: concept, score, help, rated questions, last practised (the local date of the last `question_finished`'s `at`), next due (`session_ended`'s `due_at`, `–` if none). Sorted by next due (none last), then concept. Rewritten (temp file and rename) when a concept's row changes or the file is missing, and built from every log at start-up by replaying them (no run is started). No `## My notes` is created, but one the learner adds at the bottom is kept byte for byte. A concept whose id is `index` would share the file name. | the daemon |

### The memory page's recurring mistakes

At most 8 bullets, deterministic (ties broken by text), no tables:

- **Failing case labels** (from `ran.failing_cases`) that failed in 2 or more
  questions or 3 or more runs (a label counts once per run), as `**label**
  failed in N runs, M questions: stem, stem, stem +K more`, most questions
  first, then most runs.
- **The coach's words** (the last 20 `coach_said`), grouped by gist: a reply
  that names a failing case label (3+ characters, case ignored; the longest
  named wins) goes with that label, any other by its first five words,
  lowercased, punctuation dropped. A group recurs when it spans 2 or more
  questions or holds 3 or more replies. One whose label has a bullet adds
  the newest reply to it as a sub-bullet (`- The coach said: "…"`); the
  others get bullets of their own (at most 3), `The coach said this N times
  in M questions (stems): "newest reply"`. Replies are put on one line and
  cut at 100 characters.
- **v1.4: issues the coach had to repeat** (`coach_repeated`), first, at
  most 3, newest first: one per question and line, with the most times in a
  row, as `**Told N times in a row** on stem, line L: "newest words"`.
- `None yet.` when nothing recurs.

## Env

| Variable | Effect |
|---|---|
| `XDG_DATA_HOME` | Where the files above live (default `~/.local/share`). |
| `GLEAMDRILL_COACHD=0\|off\|false` | The TUI doesn't start the daemon. |
| `GLEAMDRILL_COACHD_CMD` | Shell command the TUI runs instead (tests: a fake). |
| `GLEAMDRILL_JUDGE=0\|off\|false` | The judge is off: every `offer_followup` gets the default answer at once. |
| `GLEAMDRILL_JUDGE_CMD` | The command the daemon runs instead of `claude -p --model sonnet …`, with `/bin/sh -c`, in the judge's temp folder, the turn on stdin. It prints the answer object, or claude's JSON envelope. |
| `GLEAMDRILL_JUDGE_TIMEOUT_MS` | The judge's time limit (default 15000), as waggle's `timeout`. |
| `TMPDIR` | Where the judge's and the coaches' temp folders go (`waggle/command.temp_dir`, default `/tmp`); each is removed after. |
| `GLEAMDRILL_COACH=0\|off\|false` | v1.3: the daemon runs no coach (no `coach` capability; `coach_open` gets an error). The TUI's coach is off too. |
| `GLEAMDRILL_COACH_CMD` | v1.3: the command the daemon runs as the coach instead of `claude -p --model haiku …`, as `/bin/sh -c "exec <command>"` in the coach's temp folder, stream-json on stdin and stdout (the same variable the TUI honours). |
| `GLEAMDRILL_COACH_TIMEOUT_MS` | v1.3: how long a question's coach may live (default 3600000), as waggle's `timeout`. |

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
  events, skipped questions, `recent`, due dates), the protocol, the memory
  page (My notes kept byte for byte, recurring mistakes from crafted states),
  `memory/index.md` (rendering and order, My notes kept only if added, a
  replay of several logs on disk, an old log to the same score and help),
  logs written by waggle 0.2 (`test/fixtures/v0_2`, from a scripted session
  on the 0.2 shipment) replaying to the same state, history, `tune` and
  transcripts (`replay_test`),
  and the daemon on a temporary folder: state
  lines, a killed run coming back with the same state, a second daemon
  replaying the log, pending events, appends while a killer process kills
  the run at random, the index following every concept and written again
  after it is deleted, the index built from earlier logs at start-up with no
  run started. The judge: its command, turn and reply parsing, and
  fake judges through the daemon (a good pick, a null pick, a pick that
  isn't eligible, an ask too long, garbage, a non-zero exit, a hang killed
  at a 300 ms limit and a running judge cancelled by `quit` (no process
  under the judge left, grandchildren included, the folder gone), a run
  killed while the judge thinks (the reply still comes, once), the prompt's
  rules as the judge receives them, the judge off, no eligible ids). The
  live coach (`coach_test`, fake coaches as shell scripts speaking
  stream-json): turns and replies make the round trip (the coach told each
  turn as a user line, given the TUI's prompt), the question's log replays
  to the same transcript in a second daemon and through `coachd
  transcript`, `quit` kills the coach and a grandchild and removes its
  folder with nothing more logged, a close just before `quit` finishes, a
  coach that exits (or can't run) is a `coach_status` `error` and a
  `coach_closed` error, one live coach per question (a second open closes
  the first), a coach past its time killed, the coach off. The protocol's
  ops, lines, stream-json reading and command lines (`protocol_test`).
- `coachd/test/roundtrip.sh` (by hand, after `make coachd`): the real
  shipment over stdin and stdout in a throwaway `XDG_DATA_HOME`: a scripted
  session, a restart with `get` and `history`, `kill -9` mid-session, pending events, recurring
  mistakes on a page, `memory/index.md` listing every concept (and rebuilt the same at start-up
  after it is deleted), the live coach with a fake `GLEAMDRILL_COACH_CMD`
  (open, two turns answered, closed, its process gone, `coachd transcript`
  listing and printing the question), a fake judge with a child and a
  grandchild still thinking at `quit` and at EOF (nothing of it left once
  coachd has exited, its folder gone; this failed on 0.3.0-pre, where
  `hive.stop` returned before the command was killed), start-up time.

## How replay works

- The hive (`waggle/hive`) starts a concept's run the first time its id is
  woken: by an `append` or a `get`. The run reads the concept's whole log and
  folds every event through `apply` before it takes a message. A concept
  with no log starts at score 0, help 10.
- A run stops after 60 s with nothing to do, and the next op for its
  concept starts it again from the log. A run that crashes is restarted by
  the hive's supervisor and replays the same way; other concepts carry on.
- **Every append is confirmed.** The daemon appends with
  `hive.append_with_id`, the TUI's id as waggle's event id, which returns
  once the event is written and applied. If the run dies first, waggle
  tries again (up to 10 times, 5 s each, set on the hive) on the run that
  replaced it; if the first try had written the
  event after all, waggle sees the id and doesn't log it twice. Only then
  does the daemon read the next line. A failed append writes an `error`
  line.
- **No state line is lost to a restart.** State lines, memory pages, the
  index and judge replies come from one projection over the concept logs
  (`hive.project_with`), which waggle feeds every logged event once, in
  order, across crashes and idle stops. At start it reads each log once:
  those events only build the index (`replay`), written when they are all
  read (`replayed`); every event after writes lines and pages (`handle`).
  `get` waits for it to catch up (`hive.caught_up`).
- The tests kill the run at random moments while 40 events are appended
  (`appends_survive_a_run_killed_at_any_moment_test`, `waggle/testing.chaos`):
  every event lands once and gets one state line, in order.
- Each event is synced to its file before it is applied, so anything a state
  line has shown survives `kill -9` or the machine stopping. A frame cut short
  by a crash mid-write is skipped on read.
- Events are applied at most once: waggle keeps every id it has logged, so
  `pending.jsonl` lines that reached the log already, or an event the TUI
  sends twice, change nothing. A 0.2 log that holds an id twice (0.2 logged
  repeats, and `apply` skipped them) collapses to the first on read.
- The memory pages are never read back, except their `## My notes` section:
  delete one and the next event writes it again from the state. The same
  goes for `memory/index.md`, which the next start-up also rebuilds.

## Code

| Module | What |
|---|---|
| `coachd.gleam` | `main`: `tune`, `transcript`, or the daemon served over stdin and stdout by `waggle/serve`. |
| `coachd/daemon.gleam` | The hive, the projection (state lines, memory pages, the index, judge replies), ops, the judge as waggle work, the coaches' hive and the live coaches as workers, pending replay. |
| `coachd/store.gleam` | The log codec (JSON text as bytes) and the reader for 0.2 frames. |
| `coachd/understanding.gleam` | §3: `p`, `e`, `U`, forgetting, help, and `Params`, the formula's numbers. Pure. |
| `coachd/tune.gleam` | `coachd tune`: replays the logs with candidate numbers. Read-only. |
| `coachd/state.gleam` | `init`, `apply`, STATE JSON. Pure. |
| `coachd/event.gleam` | EVENT decoding into a sum type with `Unknown`. |
| `coachd/protocol.gleam` | Op parsing, the lines the daemon writes. |
| `coachd/history.gleam` | Score and help after each rated question, from a log's events with `waggle.steps_logged` (the `history` op). Pure. |
| `coachd/memory.gleam` | The memory page, its recurring mistakes, the temp-file-and-rename write. |
| `coachd/index.gleam` | `memory/index.md`: rows, rendering, order. |
| `coachd/followup.gleam` | The `offer_followup` request, the default answer, `accept`. |
| `coachd/judge.gleam` | The judge: env, prompt, turn, running it, reading and checking its reply, its events. |
| `coachd/coach.gleam` | v1.3: the live coach: env, command, the work that runs it for a question, stream-json, its lines and events. |
| `coachd/transcript.gleam` | v1.3: a question's transcript, the coaches' runs' state: `apply`, rendering, `coachd transcript`. Pure but for the CLI. |
| `coachd_ffi.erl` | Re-encoding decoded JSON, the My notes section, local dates, `entrypoint.sh run`'s arguments, the PATH check. |

## What waggle does, what coachd does

Since T422 (waggle 0.3), coachd keeps only what is about coaching:

| waggle 0.3 | coachd |
|---|---|
| Logs, the envelope (id, time, step), dedupe by event id, retries on a restarted run (`hive.append_with_id`) | The TUI's event id passed through; the JSON event text and its codec, the 0.2 reader (`store.gleam`) |
| One projection fed every logged event once, in order, across restarts, the start-up read apart (`hive.project_with`, `caught_up`) | What it writes: state lines, memory pages, the index, judge replies |
| Background work with time limits and cleanups; workers with an inbox and emit (`start_worker`, `send`) | The judge and the coach themselves, their events and lines |
| Running a command with stdin from a file, killing its tree and group, temp folders (`waggle/command`) | The judge's prompt, turn and reply checks |
| A long-lived child in lines (`waggle/process`) | stream-json turns and replies |
| The stdin/stdout loop, EOF, CRLF, exit codes (`waggle/serve`) | Ops and their replies (protocol v1.3) |
| Temp dirs, kills, chaos, polling and OS process checks in tests (`waggle/testing`) | The tests themselves, and the 0.2 replay fixture (`test/fixtures/v0_2`) |
