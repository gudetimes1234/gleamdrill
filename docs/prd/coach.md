# The coach: Claude watches you drill, and concepts replace cards

Status: planned (2026-12-17). Threads: tsk `--thread coach`.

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
   triggers, the strip and keys, the record. Works on any drill.
2. **Concepts and sessions**: `drills/concepts`, the session flow, the
   understanding rating, one card per concept, the new scheduler steps.
3. **Check for understanding**: the chat before the code.
4. **Fix/finish content**: concepts for linked-list pointers, binary search,
   tree traversal and Snake, made of small fix/finish steps in plain JS.

## Not in scope

- Server sync of concept cards and the coach record.
- The web app.
- Any coach during the Amplitude screen itself: that interview allows no AI.
