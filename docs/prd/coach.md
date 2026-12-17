# The coach: Claude watches you drill, and concepts replace cards

Status: milestone 1 built (2026-12-17); the rest planned. Threads: tsk `--thread coach`.

## Why

A drill today is one card per problem, graded on whether you remembered the
whole answer. That makes it hard to learn the *idea* behind a problem, gives
no help while you type, and schedules relearning 10 minutes later, which is
too soon to be useful.

What the learner wants instead:

- A coach that watches as they type in their own editor and says what they
  are forgetting, one line at a time: "store `head.next` before you move
  `head`, or you lose the rest of the list."
- Short sessions per concept: three or four small steps, each one fixing or
  finishing a piece of code (a binary search, a tree walk), then a rating of
  how well they understood the concept.
- Scheduling in useful lengths: 30 minutes and 1–2 hours are good, a day or
  two is fine once a concept is solid, and 10 minutes is never right.
- A check before the code: restate the problem and ask the questions you
  would ask an interviewer, and get answers.
- A record over time, so the coach knows what you keep getting wrong.

This builds on the TUI, not a new app. The editor already runs inside the
code pane (`docs/prd/tui-pane-editor.md`), and the sitting already holds what
a coach needs: the problem, its tests, the draft and the last run.

## How it works

### The coach process

The TUI starts the `claude` CLI in the background, headless, on Haiku, using
the learner's own Claude Code login (no API key). It gets a coaching system
prompt and no tools. The TUI talks to it over stream-json on stdin/stdout.
`GLEAMDRILL_COACH=0` turns it off; `GLEAMDRILL_COACH_CMD` swaps in another
command (tests use a fake).

### What it sees

- The prompt, the harness cases (labels and expected values), the walk steps
  and the per-line hint/why notes for the problem.
- The code as it is typed: nvim is started with an autocmd that writes the
  buffer to a side file on every change, and the TUI watches that file.
  Other editors are seen on `:w`.
- Every run result: which cases failed, or the error and its line.

### When it speaks

The TUI asks the coach after about 3 seconds of idle once the code has
changed (at most every 20 seconds), after every run, and when the learner
presses the ask key. The coach answers in JSON:
`{ "kind": "silent" | "hint" | "error" | "ok", "line": n?, "text": "..." }`.
It stays silent unless it has something useful to say. A hint appears in a
strip of two or three rows under the code pane, with a marker on the line it
names. There are keys to ask, to mute, and to bring the last hint back.

### The record

`~/.local/share/gleamdrill/coach/<concept>.jsonl` logs hints, mistakes, run
results and ratings. At the start of a session the coach gets a summary of
it, and uses it to choose the next steps and what to watch for.

## Concepts and sessions

A concept is a named idea with an ordered list of steps. Each step is an
existing drill (same starter, harness and solutions), usually a small "fix
this" or "finish this" piece of a bigger problem.

Concepts live in `drills/concepts/<id>.txt`:

```
title: Linked list pointers
track: Amplitude Tech Screen
summary: Walk and relink a singly linked list without losing nodes.
steps:
  amp42_walk_list
  amp41_build_list
  amp43_kth_from_end
  amp14_swap_kth_head
```

(The exact format is fixed by the content milestone; the generator compiles
these like `drills/patterns/`.)

A session serves three or four steps of one concept, chosen weakest first
from the record, then asks one question: how well did you understand it,
1 to 4. That rating reviews the concept's FSRS card. There is one card per
concept, kept in the TUI's guest store for now (server sync comes later).

Scheduler for concepts: learning steps 30 and 120 minutes, relearning 30
minutes, and a maximum interval of 2 days for now. All three are settable.

## Check for understanding

Before the code pane opens, a short chat: the learner restates the problem
and asks clarifying questions, and the coach answers like an interviewer,
from the prompt and the harness cases. It can be skipped with one key, and
it is logged.

## Milestones

1. **Coach in the editor**: the coach process, the live side file, the
   triggers, the strip and keys, the record. Works on any drill. Built
   (T406), see below.
2. **Concepts and sessions**: `drills/concepts`, the session flow, the
   understanding rating, one card per concept, the new scheduler steps.
3. **Check for understanding**: the chat before the code.
4. **Fix/finish content**: concepts for linked-list pointers, binary search,
   tree traversal and Snake, made of small fix/finish steps in plain JS.

## Milestone 1 as built

`tui/src/gleamdrill_tui/coach.gleam` (state, triggers, turn builder, reply
parser, record) and `coach_ffi.mjs` (the process, the side file's stamp, the
JSONL append); wired into `app.gleam`, drawn by `view.gleam`, keys in
`keymap.gleam`.

**The process.** One long-lived child per drill (restarted when the drill
changes, so the conversation holds one drill), started when a coached drill
opens:

```
claude -p --model haiku --effort low \
  --input-format stream-json --output-format stream-json --verbose \
  --tools "" --strict-mcp-config --setting-sources "" \
  --no-session-persistence --disable-slash-commands \
  --system-prompt "<the coach's prompt>"
```

run in a temp folder, with pipes for stdin, stdout and stderr (never the
app's terminal), unref'd so it can't keep the app alive. Each turn is one
`{"type":"user","message":{"role":"user","content":"..."}}` line; the reply
is the `result` message's text. The first turn of a drill carries the prompt
(tags stripped), the cases (TypeScript `[label, show(expected), attempt(...)]`
and Python `__case__` rows read as `label: call → expected`, other harnesses
from their `run` on, cut short), the walk's steps with hints and whys, a
pattern's per-line notes, and the record's summary; every turn carries the
event, the last run (failed cases with expected and actual, or the error and
its line), a diff since the last turn (eight lines at most) and the numbered
code. It dies: restarted after 5 s, up to 3 times in a row (`c` tries again
after that). No reply in 45 s: killed and restarted. Quitting stops it.

**Latency** (measured 2026-12-17, Claude Code 2.1.341, Haiku): process
start ~0.35 s; first turn of a drill (with the drill's context) 2.9–3.1 s;
later turns 1.0–2.9 s; a turn after a run 1.4–2.9 s. The persistent session
works, so there is no per-turn `--resume` fallback.

**Live code.** nvim and vim are started with
`-c "autocmd TextChanged,TextChangedI <buffer> silent! call writefile(getline(1,'$'), '<dir>/.live')"`
(the user's config still loads); the app looks at that file's stamp every
250 ms and reads it when it changed. Other editors: the saved file, on `:w`.
The built-in editor: its text. `:w`, `:wq` and `r` work as before; the side
file never becomes the draft.

**Triggers.** After 3 s of stillness with the code changed since the last
turn, at most every 20 s (`coach.idle_ms`, `coach.auto_gap_ms`); after every
run; on the ask key. One turn at a time: a run or an ask while one is out
goes when it is answered. A reply about code that has since changed by more
than three lines is shown dim, marked "about older code". Silences aren't
shown. Muted, only the ask key speaks.

**Reply.** `{"kind":"silent"|"hint"|"error"|"ok","line":n|null,"text":"..."}`;
the parser takes the first balanced `{…}` in the text that reads as one
(fences and chatter ignored, a line number written as a string accepted);
anything else is dropped and logged as `unreadable`.

**UI.** Three rows under the code pane (the code shrinks, the output keeps
its rows): `◆ coach`, its state (thinking with a spinner, muted, which
earlier hint), then the message in two rows, red for an error, yellow for a
hint, green for ok, with `line n ·` first. The plain code view marks the
line with a yellow `▶`. Keys: `c` ask, `m` mute/unmute, `h` earlier hints;
`C-a c`, `C-a m`, `C-a h` anywhere (the prefix table's "coach" group), so
they work while nvim has the keys.

**Record.** `$XDG_DATA_HOME/gleamdrill/coach/<title-slug>.<language>.jsonl`:
`turn` (reason, FNV hash of the code, line count), `reply` (kind, line,
text, latency, stale), `run` (passed/total and failed labels, or the error),
`failed`/`unreadable`, each with a timestamp. `coach.summarize` turns it into
one line (hints and errors given, runs and passes, cases failed before, the
last two things said) for the drill's first turn.

**Not yet.** The record is per drill, not per concept (milestone 2). The
nvim pane gets no gutter marker, only the line in the strip. The coach keys
are listed in the `?` help even with the coach off (the hints hide them).

## Not in scope

- Server sync of concept cards and the coach record.
- The web app.
- Any coach during the Amplitude screen itself: that interview allows no AI.
