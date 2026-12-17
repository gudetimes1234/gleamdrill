# Coach, next: memory into the coach, more waggle, a modern screen-adaptive TUI

Status: approved 2026-12-17; building now. Epics on tsk thread `coach`; Phase 4 is steps on T395.

## Context

The waggle/memory explainer listed what's built and what could come next. The user wants all of the
"could" list built, in phases, plus a TUI that **adapts to screen size** (phone-width Termux up to a
wide monitor) and looks **modern, Lazygit/Charm style**. Timing (user, latest): **build it all now.**
The protection for Monday is the stable copy: it moves only to commits that pass every check, and
not at all on Monday.

### Build order (agents in parallel where nothing is shared)

- **Wave 1, in parallel:** Phase 0 (TUI coach), Phase 1 (waggle repo), Phase 4 steps 1-2 (render
  snapshots, vendored etui with a batched writer).
- **Wave 2:** Phase 2 (after Phase 1), Phase 4 steps 3-5 (after the snapshots exist).
- **Wave 3:** Phase 3 (after Phase 2), Phase 4 step 6 (needs Phase 2's `history`).
- **Wave 4:** Phase 5.
- One agent at a time edits `app.gleam`/`view.gleam`/`coach.gleam`; I merge each branch into
  `feat/tui-coach` locally and re-run every check before the next wave.

Facts the plan rests on (from two read-only explorations):
- The Haiku coach's first turn already has a first-only block, "LEARNER'S RECORD ON THIS CONCEPT"
  (`tui/src/gleamdrill_tui/coach.gleam:537-567`, built from `app.gleam:3006`, record from
  `app.gleam:3260`). The concept id is known there (`Brief.id`, the same key sent to coachd).
- waggle's `background`/`race`/`gather` append with a plain send, so they lose results the same way
  plain appends do (issue 1). `background` has no timeout; `cancel` won't kill the `claude` child.
- `waggle.history`/`state_at` take any apply function and need no run, so "score over time" and
  "replay with other numbers" need no `fork`. The formula numbers are hard-coded in
  `coachd/src/coachd/understanding.gleam`.
- `ran` events carry only a count of failing cases; the TUI has the case labels (`app.gleam:3428`,
  `model.CaseResult`). `session_ended`'s `due_at` is decoded but dropped by `apply` (Phase 3 keeps it).
- TUI rendering: full rebuild each frame, then etui diffs. On Node every `set_string` copies the
  whole cell array (`etui/buffer.gleam:358-397`), so drawing cost grows with writes × screen size.
  etui is a third-party hex package (lupodevelop/etui 2.0.0), not the user's.
- Layout: below 90 columns the drill is one pane with tabs; list columns are fixed (9+24+46); the
  concepts popup is fixed at 76 wide; palette is 13 hard-coded Catppuccin truecolor values with no
  256/16-colour fallback and no `NO_COLOR`; key hints are crammed into pane borders. No render
  snapshot tests exist.
- T395 (TUI navigation PRD, `docs/prd/tui-navigation.md`, in review, 2/6) already plans breakpoints,
  render snapshots (M3) and focus by border weight (M4). T415 (concept sessions replace the whole
  TUI) is open. The redesign must fit both.

## Phase 0: memory page into the Haiku coach

Small, and it closes the gap the explainer found: `## My notes` reaches Sonnet but not the coach.

1. In the TUI, read `<data_dir>/memory/<name>.md` when a concept question starts. `<name>` is mangled
   exactly as `coachd/src/coachd/memory.gleam:18-31` does it (`/`, `\`, NUL → `_`; `""`, `.`, `..`
   get a `_` prefix). Missing file: no block.
2. Add it to the first-turn block in `coach.gleam:537-567` under "MEMORY PAGE (from the coach daemon;
   'My notes' is the learner's own words)". Cap at 6,000 characters, always keeping `## My notes`
   whole (cut the questions table first).
3. Tests (`tui/test/coach_test.gleam`), fake coach via `GLEAMDRILL_COACH_CMD` capturing turns: the
   page and My notes appear in the first turn only; no page, no block; a huge page is capped with My
   notes kept.
4. Work in a worktree branch off `feat/tui-coach`; merge back; move the stable copy
   (`~/github/_gleam/gleamdrill-tui-run`) only from a green commit.

## Phase 1: fix waggle first

The waggle features in Phase 2 append through the same lossy path, so fix the library before using
more of it. This is step b of T285 (Side projects upkeep); it becomes its own epic here.

1. In `~/github/_gleam/waggle`: a confirmed `append` (call, not send), subscriptions that survive a
   restart (kept by the hive per id), `subscribe` that returns the current step so nothing is missed,
   a configurable restart limit that never kills the caller, and a timeout plus an `on_cancel` cleanup
   hook for `background`/`race`.
2. Tests in waggle for each; bump to 0.2.0. Publishing to hex needs the user's go-ahead at that time;
   until then coachd uses a path dependency.
3. In coachd, delete the workarounds the fixes make redundant (`deliver` retry loop, re-`Watch` on pid
   change, `Settle`), keeping the `apply` id-skip. The kill-at-random test must still pass 20/20.

## Phase 2: coachd uses more of waggle

1. **Judge through waggle.** `race(run, [judge, deadline], accept)` replaces `spawn_unlinked`: the
   judge's answer or a timeout default lands as a logged event; the `followup` reply line is written
   from that event. `on_cancel` kills the `claude` child and removes its temp folder.
2. **Progress over time.** New protocol op `history` (concept) → a list of `{at, score, help,
   questions}` after each rated question, from `waggle.history` zipped with the log's `at` stamps.
   The TUI shows it in Phase 4 (sparkline per concept).
3. **Tuning on real history.** Move the formula numbers into a `Params` record passed to `apply`;
   add `coachd tune` (a CLI subcommand) that replays every concept log with current vs candidate
   numbers and prints where score and help would have ended. Read-only; no fork needed.
4. **Coach hints and failing cases as events.** Additive protocol fields: `ran.failing_cases`
   (labels) and a new `coach_said` event (stem, line, text). Old logs still replay.

## Phase 3: richer memory pages

1. **Recurring mistakes** section: failing case labels and coach hints that repeat across questions
   (from Phase 2's events), plus the judge's notes.
2. **`memory/index.md`**: every concept's score, help, last practised and next due, one table.
   `apply` keeps `due_at` from `session_ended`; the scribe rewrites the index when any concept changes
   and builds it from all logs at start-up.
3. The Haiku coach (Phase 0) and the judge read the richer page with no further change.

## Phase 4: modern, screen-adaptive TUI (Lazygit/Charm style)

Done as T395's remaining M3/M4 plus the new look, designed around the concept-first flow T415 wants.
Keys stay as they are; T395 M2 (dropping `C-a`) remains its own decision.

1. **Render snapshots first.** Plain-text snapshots of the main screens at 40×20 (phone), 80×24,
   120×40 and 200×60. Every later step is reviewed against them.
2. **Fast frame writes.** Vendor etui 2.0.0 into the repo (`vendor/etui`, MIT, licence kept), add a
   batched writer (one copy per frame, not per write), use it via a path dependency. No GitHub fork
   or upstream PR without asking. Measure with
   `tui/dev/frame_cost.gleam`, extended to the drill and nvim pane. This unlocks etui's widgets
   (scrollbar, sparkline, tabs) without the per-write cost.
3. **Theme tokens.** Replace the 13 constants with semantic tokens (accent, text, dim, surface,
   success, error) in one module; truecolor with 256- and 16-colour fallbacks; `NO_COLOR`; meaning
   never by colour alone.
4. **Charm look.** Dim rounded borders, focused pane in the accent colour with a title chip; key hints
   move out of borders into one bottom key bar that shortens by width; cleaner status line; dim
   secondary text; line numbers dimmed.
5. **Breakpoints.**
   - Under 60 columns (phone): one pane with a tab row, prompt collapsed to one line, compact bars.
   - 60-119: code with prompt and output stacked beside or below it.
   - 120+: three columns, prompt capped at a 70-column reading width.
   - List columns flex to the width; popups (concepts, help) become full screens below 80 columns.
6. **Concept-first screens.** The concepts list becomes a home screen with score bars, help level and
   a progress sparkline (Phase 2 `history`); the rating screen becomes a 0-10 bar picker.

## Phase 5: the Haiku coach as a waggle run

Move the live coach process into coachd, one run per question, so every hint and edit is an event
end to end. The TUI keeps its current in-process coach as the fallback when coachd is off. Built
last; if it can't pass every check by Saturday night, it stays on its branch, unmerged.

## Tracking and guard rails

- tsk, never bd. A PRD at `docs/prd/coach-next.md`; one epic per phase on thread `coach`, each
  `--after` the last (Phase 0 after T413). Phase 4's steps go on T395 (its M3/M4 already cover
  snapshots, breakpoints and focus) plus a "Charm look" step, rather than a duplicate epic.
- Work in worktree branches; never push or touch main without asking. Throwaway XDG folders for every
  run. `prlimit --core=1:1` for anything that may crash. Commits name the epic id.
- Every commit passes: `cd tui && gleam test`, root `gleam test --target javascript`,
  `make fsrs-test`, `cd coachd && gleam test`, `cd drills/ts && bun verify_all.ts`, and from Phase 4
  the snapshot review.

## Verification

- **Phase 0:** the fake-coach tests above; one live run in tmux with a throwaway data folder whose
  memory page has a My-notes line, checking the coach's first reply can refer to it (1-2 Haiku calls).
- **Phase 1:** waggle's new tests; coachd's kill-at-random test 20/20 with the workarounds removed.
- **Phase 2:** fake-judge tests for race/timeout/cleanup (no `claude` or temp folder left); `history`
  op round-trip in `coachd/test/roundtrip.sh`; `coachd tune` on a copied log.
- **Phase 3:** memory page and index snapshot tests in coachd; index rebuilt after deleting it.
- **Phase 4:** snapshot diffs at all four sizes; frame_cost before/after on the drill with nvim; a
  live run in tmux at 40, 80 and 200 columns; `NO_COLOR=1` run.
