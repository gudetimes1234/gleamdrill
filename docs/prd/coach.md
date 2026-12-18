# The coach: Claude watches you drill, and concepts replace cards

Status: milestones 1–4 built (2026-12-17): the coach, concept sessions, the
check for understanding, and the concept content. Threads: tsk `--thread coach`.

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

The `claude` CLI runs in the background, headless, on Haiku, using
the learner's own Claude Code login (no API key). It gets a coaching system
prompt and no tools, and is spoken to over stream-json on stdin/stdout.
On a concept's step the coach daemon runs it, one process per question, so
the question's whole coach transcript is in the daemon's log; anywhere else,
or when the daemon can't, the TUI runs it itself (see "Where the coach
lives (T420)" below). `GLEAMDRILL_COACH=0` turns it off;
`GLEAMDRILL_COACH_CMD` swaps in another command (tests use a fake), on
either path.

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
   Built (T408), see below.
3. **Check for understanding**: the chat before the code. Built (T409),
   see below.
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

**Not yet.** The nvim pane gets no gutter marker, only the line in the
strip. The coach keys are listed in the `?` help even with the coach off
(the hints hide them).

## Milestone 2 as built

`tui/src/gleamdrill_tui/concept.gleam` (the cards, the scheduler, the guest
file's block, the record's history, the step picker, the record summary);
the session in `app.gleam` (`Session` on the `Sitting`), keys in
`keymap.gleam`, drawn by `view.gleam`. The concepts themselves are the
generated `gleamdrill/content/problems/generated/concepts` (milestone 4), and
a step is played as the Concepts track's drill (`concepts.ref_for`).

**Starting one.** `c` on the study window opens the concepts list: each
concept with its step count, when its card is due ("new", "due now", "due in
2h") and its last rating. `j`/`k` move, `↵` starts a session, `esc` closes.

**The steps.** A session serves three steps, or four when four or more are
failing or unseen (so a new concept gets four), picked by `concept.pick`
from the concept's record: a step whose last try failed first, then one
never served, then one passed with help (a coach hint or error, or a
solution shown), then one passed cleanly; fewer tries first within each,
the concept's order last. A step passed cleanly in the last session is left
out unless that leaves fewer than three. They are served in the concept's
order (easiest first). Each step is an ordinary drill: same panes, `e` and
`r`, the coach and its strip; it always starts from its starter, and its
draft is dropped when the step ends. There are no grades: `n` ends the step
(the record keeps whether a run passed, the runs, the coach's hints and
errors, whether a solution was shown, and the questions asked) and opens the
next.

**The rating.** After the last step: the steps and how they went, then
"How well did you understand Binary search?" with `1` again, `2` hard, `3`
good, `4` easy, each with the due time it would give ("1 again · in 30m",
"3 good · in 2h", "4 easy · in 2d"). The rating reviews the concept's card
and the summary says when it is due ("Binary search: rated again · due in
30m"); `↵` goes back to study.

**The scheduler.** `concept.scheduler`: fsrs's defaults with learning steps
`[30, 120]` minutes, relearning `[30]` and `maximum_interval: 2` (days; the
fsrs config already had the field, so fsrs is unchanged and the per-problem
defaults stay `[1, 10]`, `[10]`, 36500), fuzz off. A new concept: again
30m, hard 75m, good 2h, easy 2 days; from the second step good graduates to
1–2 days. Tests in `fsrs/test/fsrs_test.gleam` (`concept_*`).

**Where it lives.** The cards and the settings are in the guest file,
`$XDG_DATA_HOME/gleamdrill/guest.json`, under a `concepts` key after the
archive's own:

```json
"concepts": {
  "version": 1,
  "settings": { "learningSteps": [30, 120], "relearningSteps": [30],
                "maximumDays": 2, "chatConcepts": true, "chatDrills": false },
  "cards": [{ "id": "binary-search", "state": "learning", "step": 0,
              "stability": 0.21, "difficulty": 6.4, "due": 1797529026.9,
              "lastReview": 1797527226.9, "lastRating": 1, "reviews": 1 }]
}
```

The web's import ignores the key, so the file is still an export; a file
without it (every file from before) reads with no cards and the default
settings, and each field is optional. A block that doesn't read refuses the
file, as a bad archive does. The cards are kept there signed in too (no
server sync yet). The three scheduler values are set by editing that block
(with the app closed: it writes the file); the settings window shows them.

**The record.** `coach/<concept>.concept.jsonl` gets a `step` event per step
(`session` = its start in ms, `step` = the stem, `title`, `passed`, `runs`,
`hints`, `peeked`, `questions`) and a `session` event at the rating (the
steps, passes, hints, questions, `rating`, `due_s`). Every event in a step's
drill record (`turn`, `reply`, `run`, `ask`, `answer`, `chat`) carries
`"concept": "<id>"`, so the drills' records join to the concept.
`concept.summarize` turns the concept's record into a line (sessions and
their ratings, steps played and passed, hints, solutions shown, the steps
not passed).

**The coach in a session.** Every turn says `CONCEPT SESSION: <title>
(<summary>), step n of m`; the drill's first turn adds the concept record's
summary, so the coach sees what the learner keeps getting wrong across
sessions. It also adds the daemon's memory page for the concept
(`memory/<concept>.md`, read when the question starts, file name mangled as
coachd does) under `MEMORY PAGE (from the coach daemon; 'My notes' is the
learner's own words)`, capped at 6,000 characters with `## My notes` always
whole: the questions table's oldest rows go first, then lines from the
bottom of the rest. No page, no block (T416).

## Milestone 3 as built

**The chat.** When a step opens with the coach on, the code column (code,
strip and output) shows "check for understanding" instead: a line to say the
problem back and ask questions (etui's `widgets/input`, `› ` prompt), and
what was said above it, `you · …` and `coach · …`, newest at the bottom.
`↵` sends the line; `↵` on an empty line, or `^d`, ends the chat and opens
the code; `esc` skips it. The line edits with ← → home end, backspace,
`^k`, `^u`; a paste goes in whole. With the coach off (or `claude` missing)
there is no chat. It is on for concept sessions and off on other drills by
default; `k` and `K` in settings turn each on or off (kept in the guest
file's `concepts.settings`).

**The turn.** `coach.Clarify(question)`: `EVENT: CLARIFY. Before coding, the
learner says, as to an interviewer: "…"`, with the drill's context on a
first turn as usual (the prompt, the cases, the plan, the records). The
system prompt has a CLARIFY part (`coach.clarify_prompt`): answer as the
interviewer from the prompt and the cases, say whether a restatement is
right, never reveal the approach, the bug or code, one or two sentences, as
`{"kind":"answer","text":"…"}`. `coach.parse_answer` takes the first object
with a `text`, or else the reply's text. One question at a time; a failed or
unreadable answer says so in the chat.

**The record.** `ask` (the text), `answer` (the text, ms), and `chat`
(skipped or not, how many questions) in the drill's record, with the
concept; the step's `questions` in the concept's.

Measured (Haiku, 2026-12-17): a first CLARIFY turn answered in about 1 s.
Asked "Can nums be empty, and can the target be outside the range?" on the
never-ending binary search, it answered "Yes, nums can be empty: search([],
1) must return -1. The target can be outside the range too: 2 and 13 are
not in the list and must return -1…", from the cases, without the fix.

**Not yet.** The concept scheduler's values have no keys (edit the guest
file). The chat takes the whole code column, which is roomy for a few
questions. A step played from the Concepts track outside a session is an
ordinary graded drill, and its record events carry no concept.

## Help bands as built (T413)

The coach follows the help level (plan §6) in concept sessions; other
drills keep the rules of milestone 1.

**The level.** The question's level is the daemon's at `question_started`
(10 while it hasn't said, or is off) plus the `+`/`-` nudge, kept between 0
and 10 (`app.effective_help`). It is put on the coach (`Coach.help`) on
every tick, run and turn, and goes back to the daemon's at the next
question. Outside a concept session `Coach.help` is None.

**When it speaks.** `coach.band(help)`: 7–10 `Full`, 3–6 `Nudge`, 0–2
`Quiet`. `coach.speaks(help, trigger)` is the one rule, over `Paused`,
`RunPassed`, `RunFailed` and `AskKey`:

| Band | Paused (3 s, at most every 20 s) | Passing run | Failing run | `c` |
|---|---|---|---|---|
| Full, or not a concept session | yes | yes | yes | yes |
| Nudge | no | no | yes | yes |
| Quiet | no | no | no | yes |

`coach.due` asks it before an idle turn; `coach.ran(c, passed)` replaces
`want(c, AfterRun)` after a run. Muting still skips the coach's own turns.

**What it says.** The system prompt is fixed at spawn, so each turn carries
the level in its text, after the session line: `HELP: 6/10. A nudge or a
question toward the idea: no code, and no line number unless the learner
asked.` (`coach.help_text`). Full: name the line, what's wrong and why, at
most one line of code. Quiet: a short answer, no code; at 0 the answer to
`c` is a question back. The system prompt has a short HELP LEVEL part
(`coach.help_prompt`) saying what the line means and that it wins over the
general rules.

**The chat.** A CLARIFY turn's HELP line: at 7 and up, the first answer
also names the edge cases the tests check that the learner hasn't
mentioned; 4–6, answer what is asked; 3 and below, only what is asked,
volunteering nothing, not even a missed edge case.

**Tests.** `coach_test` (bands, `speaks`, idle and run turns by level, the
turn's HELP line, the chat's) and `coach_bands_test` (a fake coach that
writes down its turns: which turns go at help 10, 5 and 1; a nudge to 4
holds for that question only; the chat at 10 and 2).

Measured (Haiku, real daemon, 2026-12-17), on the never-ending binary
search, asked with `c`. At help 10: "line 12 · When nums[mid] is less than
target, left = mid keeps left unchanged once left and right are adjacent,
so the range never shrinks…". Nudged to 4: "Once mid has been checked and
is too small, is it still a candidate for the answer? Ask yourself what the
next left should be so that mid is ruled out." (no line, no code). The
strip's waiting line follows the band too ("it speaks after a failing run,
or when asked (c)"; "only when asked (c)").

## Follow-ups as built (T412)

Plan §4, in concept sessions only (`s.concept` is `Some`); other drills
are untouched. The follow-ups are `followups.for_stem(stem)` (generated
from `drills/followups/`), each with a full harness.

**Met already.** When a question's base passes for the first time, each
eligible follow-up (not offered or decided on this question, and its
`needs` passed or met already) runs on the draft, silently and one at a
time, in file order (`app.probe`, `FollowUpProbed`): not a run, no `ran`
event, no coach. A full pass is `met_already`: `followup_outcome`, and
`✓ already: faster` (`app.kind_words`) under the run's summary.

**Gates** (`app.gate`): none if `runs_to_pass` ≥ 5 or `asked_hints` ≥ 2;
at most 1 offered a question while the daemon's score is below .6, else 2;
2 a session. Below .4 the follow-up waits for `f` (the `f follow-up` row
is shown only then); from .4 it is offered at once. With the daemon off or
not heard, the score counts as 0.

**Offer.** `offer_followup` (v1.1: `eligible` as `{id, kind, ask}`, the
code, the variants' labels and complexities, the help level, the score as a
float). The strip shows "thinking of a follow-up… (up to 15 s)" until the `followup`
line with the same `req`, or 16 s (the daemon's judge has 15 s and falls
back itself), or the daemon going away: then the first eligible, as
written. A pick that isn't eligible gets the default too; `pick: null` is
no follow-up this time, said nothing of. Shown: `followup_offered`, the
ask in the strip, and the keys `↵ take it · n next` (a context of its own,
before the editor's, like the rating screen).

**Taking it.** The prompt shows **Follow-up N.** and the ask in yellow
under the drill's prompt (the drills' prompts are plain text, so the
`<p><strong>…` form isn't used); `check.harness` becomes the follow-up's;
the title and the draft stay, so the coach's process goes on (same id).
The coach is told by a turn of reason `coach.FollowUp(id, ask)`: "EVENT:
FOLLOW-UP… the interviewer adds: "…" New tests:" with the harness's
`follow-up` case lines; a run or a pause doesn't push it out while it
waits. One run goes at once and shows the new cases red (a run lists
its failing cases first, in every drill, so they show without scrolling);
that run gets no after-run turn, so taking a follow-up is one coach turn
until the learner's next run. `ran` events carry
`followup: <id>` while it is taken; `runs_to_pass` stays the base's. A pass
sends `followup_outcome passed` and probes again (a follow-up that needed
it may now be eligible). `n` before that: `failed`, or `declined` if
nothing was run after the automatic run.

**Declining.** `n` on an offer sends `declined`; the next eligible one is
offered if the gates allow, else the question ends as `n` does (the offer
said "n next").

**The rating screen** lists the question's follow-ups: already met, passed,
not passed, declined.

**Tests** (`followups_test`, the fake daemon with `FAKE_COACHD_SCORE`,
`FAKE_COACHD_PICK`, `FAKE_COACHD_ASK`, and the real harnesses run by
node): a linear scan on cbs05 is offered `faster`, taking it swaps the
harness and the run shows the red `follow-up:` case, the reference passes
it; the reference first is `met_already` and never offered; 5 runs to pass
get none; with the daemon off, only `f`, then the default; declining; a
null pick; cll01's `tail` offered only once `recursive` passed; the coach's
process id unchanged after taking one; an ordinary drill gets no probes.

Measured (2026-12-17, real daemon, Sonnet judge, Haiku coach): a linear
scan on cbs05 at score 0 showed `f follow-up`; `f` took about 13 s
("thinking of a follow-up…") and offered "That works. Say the array holds a
hundred thousand numbers. Can you find the minimum in O(log n) time,
reading only a few dozen of them?" (`judge_said`: "Linear scan for the
first drop… O(n) time"). Taken, the run showed 6/9, the three
`follow-up: findMin on 100000 items` cases at 100001-199999 reads against
`≤ 76 reads`, and the coach (same process) pointed at line 2's loop. The
reference passed all 9; the rating screen said "✓ follow-up, faster:
passed". The next session with the reference first showed `✓ already:
faster` and offered nothing.

## The strip fits the reply (T413)

The strip was 3 rows, and a reply longer than 2 wrapped rows was cut with
"…". Now `app.strip_height` sizes it to the wrapped text (the reply with
its `line N · `, or the follow-up on offer): at least 3 rows, at most the
larger of 6 and a third of the code pane, taken from the code pane only
(`drill_layout_with` asks for the rows by the pane's size; the output pane
keeps its size; the code keeps at least 6 rows). A text still longer is
paged (`coach.pages`): each page but the last ends "… h more", and `h`
(`C-a h` with an editor in the pane) shows the next page, round to the
first; the earlier hints moved from `h` to `H` (`C-a H`). A new reply, or
`H`, starts at the first page. The coach's system prompt and the judge's
ask rule both say: at most 2 sentences and about 200 characters, a hard
limit; the strip doesn't rely on it.

## Where the coach lives (T420)

Phase 5 of `docs/prd/coach-next.md`; the daemon's side is "The live coach"
in `docs/prd/coachd.md` (protocol v1.3).

**Which path.** When a coach process is to start (`coach.should_start`),
`app.coach_route` asks where:

- a concept's step, and coachd ready with the `coach` capability in its
  `ready` line: **in coachd**. `coach.start` sends `coach_open` with the
  question (concept, stem, session) and `coach.system_prompt()`, so the
  prompt still lives here only;
- a concept's step while coachd is still starting: it waits (at most the
  5 s coachd has to say `ready`; a turn wanted meanwhile goes once it
  starts);
- any other drill, coachd off, dead or older (no `coach` capability), or a
  question whose coach hit an `error` in coachd: **here**, exactly as in
  milestone 1 (the fallback).

**The same either way.** A coach in coachd has an id like a local process
(`coach.Running(id)`, from the same count), so everything above the process
is unchanged: the triggers, the help bands, one turn at a time, the 45 s
timeout and the restarts, the strip, `c`, `m`, `h`, `H`, the chat, the
follow-up turn, the record and `coach_said`. Only the plumbing differs
(`coach_ffi.mjs` keeps both kinds): a turn goes as `coach_turn` (with its
reason), `coach.stop` as `coach_close`, a `coach_reply` line is handled as
the process's reply (`app.coach_replied`), and a `coach_status` `closed` or
`error` as its exit (`app.coach_exited`; `error` also makes the question's
coach run here from then on). coachd going away ends its coaches the same
way, and the next start runs here until it is back.

**Tests** (`tui/test/coach_coachd_test.gleam`, the fake daemon with
`FAKE_COACHD_COACH=1`, which runs `GLEAMDRILL_COACH_CMD` as coachd does): a
concept step's coach runs in the daemon (one `coach_open` with the prompt,
a turn per `c` and failing run, the reply in the strip, `coach_close` on
quitting); the same turns and reply with coachd and without; an older daemon
leaves the coach here; a coach that crashes in coachd runs here when asked
again; coachd dying takes its coach.

## Talking to the coach (T382)

The user wanted "a way to talk to the coach, a command prompt that pipes
text to it". `c` only sends a fixed "asked for a hint" turn, and the chat
before the code (the check for understanding) ends when the code opens.

**Keys.** `t` in a drill with code (`DrillCode`, `DrillStep`), and `C-a t`
in the prefix's coach group, so it works while nvim has the keys. The box is
its own context, `DrillTalk`: every key types but `↵` (send; on an empty
line, close), `esc` or `^d` (close) and `↑`/`↓`/page keys (scroll back).
Closing gives the focus back to the pane it was on, so after `C-a t` from
nvim, `esc` hands the keys back to nvim.

**Model.** The chat parts are shared: `app.Chat` has a `mode`
(`BeforeCode`, the clarify chat; `Talking`, the talk box) and a `scroll`,
and the line keys, the paste and `view.chat_view` serve both. The sitting
keeps the talk's `Chat` (`talk`, cleared by `opened` on each new drill, as
`coach.for_drill` clears the coach) apart from whether the box is open
(`talking: Option(Pane)`, the pane to go back to).

**Layout.** `app.layout` gives a `talk` rect while the box is open
(`talk_layout`): beside the code (90 columns and up) the box is the output
pane; with the output under the code (60–89) it is the band from the strip's
rows down, across the code's width (the prompt pane under it is covered);
with one pane shown (a phone, or zoomed) the code keeps the top two fifths
and the box the rest, the tab row with it. No strip shows while it is open,
and the editor's terminal is fitted to the smaller code pane.

**The turn.** `coach.Talk(text)`: the event line is `EVENT: TALK — the
learner says: <text>` (clipped to 600), with the code, the changes and the
last run as every turn has, and the ask is the `{"kind":"answer",...}`
form, read with the lenient `parse_answer`. It is not automatic: `sent`
leaves `last_auto` alone, mute doesn't stop it, and while it waits a run, a
pause or `c` doesn't push it out (`want`). At help 0–2 the HELP line says to
lead with a question back. `talk_prompt()` joins the system prompt after
`clarify_prompt()`: answer directly and conversationally in about 3 short
sentences, concepts and APIs welcome, whether an approach works and why,
never the solution, at most one line of code. It goes through
`coach_route`, so in a concept step it runs in coachd, whose `coach_turn`
takes the reason (`talk`) as a free string: coachd needed no change.

**The answer** goes to the drill's talk transcript whether the box is open
or not, and into the strip's history as a reply of kind `Answer` (drawn in
the info colour), so `H` steps back to it. The record gets `talk` and
`talk_answer` events. In a concept step it counts as a hint asked for
(`hinted`) and the daemon hears it (`coach_said`).

**Tests:** `tui/test/coach_talk_test.gleam` (the keys, the turn's text, the
prompt, a round trip with a fake coach on an ordinary drill, `C-a t` from
the editor's pane); `talk` snapshots at 40x20, 80x24 and 120x40.

## Not in scope

- Server sync of concept cards and the coach record.
- The web app.
- Any coach during the Amplitude screen itself: that interview allows no AI.
