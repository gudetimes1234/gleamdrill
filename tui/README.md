# GleamDrill in the terminal

The web app's drills, scheduler and tmux keys in a terminal, on your desktop or
in Termux on Android. It is a Gleam package on the JavaScript target, drawn with
[etui](https://hexdocs.pm/etui) and run by Node. It imports the web app's own
modules (catalogue, queue, guest store, wire format, tmux command language), so
the same drill is due on both and a grade means the same thing on both.

## Run it

You need Node 22 or newer and Gleam. Python drills need `python3`, Gleam drills
need `gleam`, Ruby drills need `ruby` (or sign in, and they run on the
server), and TypeScript drills need nothing more, since Node strips the types
itself. Go, Elixir and Haskell run on the server, so they need you signed in.

```sh
cd tui && gleam run      # or `make tui` from the repo root
```

On Termux:

```sh
pkg install nodejs gleam python ruby git    # and vim, if you want it over the built-in editor
git clone https://github.com/gudetimes1234/gleamdrill && cd gleamdrill/tui
gleam run
```

## The screen

The top row is the tab bar: the windows by number, the current one
highlighted, the track on the right. While `C-a` waits for its next key, a
`C-a …` chip shows there and the bottom row lists what can follow it. The
bottom row is the key bar: the keys that work where you are, read from the
same table the keys are, shortened as the terminal narrows (`? help` always
stays, and lists the rest).

The drill changes shape with the width:

| Columns | Layout |
|---|---|
| under 60 (a phone) | one pane at a time with a tab row; the prompt starts folded to one line (`p` opens it); the concepts screen's rows are the title, the score bar and the percentage; the help takes the whole screen (it does below 80) |
| 60 to 89 | the code across the top, the prompt and the output side by side under it |
| 90 to 119 | the code on the right, the prompt over the output on the left |
| 120 and up | three columns, the prompt at most 70 wide; past 240 the drill is centred |

The other windows are at most 120 columns wide, centred. A pane whose
text doesn't fit has a scrollbar on its right border, and stops scrolling
at its last line; wrapped code keeps its line number on its first row.

Colours follow the terminal: truecolor (Catppuccin Mocha, as the web app)
when `COLORTERM` is `truecolor` or `24bit`, 256 colours when `TERM` ends in
`256color`, the terminal's own 16 otherwise, and none with `NO_COLOR` set
(the focused pane's title, the current tab and the selected row are then
reversed, and ✓ ✗ ▶ carry the rest). The editor in the code pane is told the
background is dark unless `COLORFGBG` says it is light.

## Keys

The prefix is `C-a`, not tmux's `C-b`, so it works inside tmux and herdr
without the outer program taking it. After it come the web app's tmux keys:

- `C-a 0` to `C-a 6` pick a window, and `C-a n`, `C-a p` and `C-a l` move between them.
- `C-a s` picks a track, and `C-a (` and `C-a )` step through tracks.
- `C-a o`, the arrow keys, `C-a z` and `C-a q` work the drill's panes.
- `C-a :` opens the command line (`selectw -t stats`, `switchc -t neetcode-150-go`).
- `?` on its own (or `C-a ?`) shows the keys: this window's first, then the prefix's, grouped.
- A window number without the prefix says which `C-a` key to press.
- `C-a d` quits, from anywhere, the editor in the code pane included (the
  key bar says so where there is room); `q` also quits on the study, browse, queue,
  stats, tour and settings windows. A concept session in progress is ended
  and saved first.

In a drill:

| Key | Does |
|---|---|
| `e` | Edits your code in `$VISUAL` or `$EDITOR`, inside the code pane; with neither set, the first of nvim, vim, vi, nano, micro or hx it finds; with none of those, the built-in editor. Every key but the prefix is the editor's: `:wq` (or your editor's save and quit) puts your code back in the pane, `C-a o` leaves it running behind the other panes and `e` comes back |
| `p` | Folds the prompt away to a one-line strip, or opens it (`C-a P` while the editor has the keys) |
| `E` | Edits your code in the built-in editor, in the code pane |
| `r` | Runs the check |
| `s` | Shows the solution; again for your code |
| `[` `]` | Previous and next solution, when there are several |
| `↵` | Done: puts up the 0–10 rating (the concept sessions' picker). `0`-`9` or `t` (10) rate at once, `←`/`→` and `↵` rate by the bar, `esc` goes back to the drill ungraded. 0–3 grades again, 4–5 hard, 6–8 good, 9–10 easy |
| `n` | Skips the drill |
| `c` | Asks the coach now (`C-a c` while an editor has the keys) |
| `t` | Talks to the coach: a box to type in takes the output pane's place; `↵` sends a line, `esc` closes it (`C-a t` while an editor has the keys, and `esc` gives them back) |
| `m` | Mutes the coach's own hints, or lets them back; `c` still asks (`C-a m`) |
| `h` | Shows the next page of a reply too long for the strip, which then ends "… h more" (`C-a h`) |
| `H` | Shows the coach's earlier hints, one at a time, round to the newest (`C-a H`) |
| `esc` | Goes back to study; the sitting waits on window 6 |

On the study window, `↵` starts today's sitting and `m` adds 10 more new
drills past the daily limit. In browse, `a` queues one drill and `A` every
drill shown, so `/hash` then `A` queues a whole search. In settings, a guest
sets the daily limits: `n`/`N` 5 more or fewer new, `u` no limit, `r`/`R`
50 more or fewer reviews.

Every track schedules in steps of 30 minutes, then 2 hours, then at most 2
days; a card forgotten comes back in 30 minutes. A new card rated 0–3 is due
in 30m, 4–5 in 75m, 6–8 in 2h, 9–10 in 2 days. The settings window shows the
track's steps.

The queue is live: a card graded in a sitting that is due back within the
hour (again, 30m) comes back into the sitting at its time. When the
rest are done the sitting counts down to it, then opens it; `n` ends the
sitting instead. The study window redraws each minute, so what's due turns up
by itself.

In the built-in editor, keys type. The arrows, `home`, `end`, page up and
down move; `tab` and `shift+tab` indent; `ctrl+k` cuts to the end of the
line; `ctrl+r` saves and runs; `ctrl+s` saves and shows the solutions, and `s`
comes back; `esc` saves and closes. `?` types a `?` there, so the keys are
`C-a ?`. A paste goes in whole. The prefix still works there, and `C-a C-a`
is the start of the line.

The editor in the pane needs node-pty, which `bun install` at the repo root
builds (it needs a C++ compiler, make and python3). Where it isn't built (on
Termux, say), or with `GLEAMDRILL_NO_PTY=1`, `e` hands the whole terminal to
the editor and the app comes back when it exits. Code in the pane is coloured
with the web editor's tokenizers.

## The coach

In a drill with code to run, Claude (Haiku, through the `claude` CLI on your
own Claude Code login, no API key) watches your code and says, in a strip of
three rows under the code pane, the one thing most worth fixing, naming the
line (the plain code view marks it with a yellow `▶`). It speaks after you
pause for 3 seconds with the code changed (at most every 20 seconds), after
every run, and when you press `c`. nvim and vim write the buffer to a side
file on every change, so the coach sees unsaved code; other editors are seen
on `:w`. A turn takes 1–3 seconds and never holds up the app. The strip
grows to show the whole reply, taking rows from the code pane (the output
keeps its size), up to 6 rows or a third of the code pane, whichever is
more; a longer reply ends "… h more", and `h` shows the rest.

`t` opens a box to talk to the coach, in place of the output pane and the
coach's strip (on a phone, under the code): type a question or an idea and
`↵`, and it answers in a few sentences, seeing your code and your last run,
never with the solution. In a concept step it follows the help level (at 0–2
it asks a question back first). `↑`/`↓` scroll back; `esc` (or `↵` on an
empty line) closes the box and the focus goes back where it was. Reopened, it
shows what was said on this drill. An answer that comes after you close it is
kept, and the strip shows it too (`H` steps back to it). `m` doesn't stop it.

Each drill's record is kept in `$XDG_DATA_HOME/gleamdrill/coach/<drill>.jsonl`
(the turns, by a hash of the code, the replies and the runs); the coach is
given a summary of it on the drill's first turn.

## Concept sessions

`c` on the study window opens the concepts screen, a screen of its own
(shown as a `concepts` tab after the numbered windows while it is open; it
has no number, as the windows' numbers are the web app's). Each concept has
a row: its title, its score as a bar with the percentage (`━━━━━─── 62%`,
from the coach daemon), its help level, its rated questions, its progress
as a sparkline (`▂▃▄▄▅▅`, a cell per rated question, from the daemon's
`history`) and when it is due. The rows are grouped (Amplitude Tech Screen,
Concepts); `s` moves to the next group, and from 90 columns the other
groups are listed, dimmed, under the cursor's. The concept under the cursor
is shown in full beside the list (90 columns and up) or under it: its
summary, score, help level, questions and sessions, progress, when it is
due and was last practised, and its last questions (passed or not, the
rating, the run it passed on, the hints asked). On a phone the rows are
the title, the bar and the percentage, with the one chosen in brief under
them. With the daemon off the bars are empty and the scores `—`; with no
history the progress is blank. The histories are asked for when the screen
opens and again when a session ends, and kept while the app runs.

`↵` starts a session: three or four of its steps, weakest first by the
record, each a small "fix this" or "finish this" drill played as any other
(`e`, `r`, the coach). A step is a question: it stays open after it passes,
and `n` ends it. With at least one run, a rating comes up: how well do you
understand this now? A bar from 0 to 10 is the picker: `←` and `→` (or `h`
and `l`) move it, starting at 5, and `↵` rates by it; `0` to `9`, and `t`
for 10, still rate at once (0: I couldn't have solved it, 5: I knew the idea
but needed help with the code, 10: I knew the idea and remembered all of
it). `esc` skips the rating (logged unrated). When the daemon has counted
the rating (it never holds up the next step), the key bar says what it
changed: `Binary search · score 42% → 51% · help 6 → 5`. With no run, `n`
skips it, unrated. `esc` on a step leaves the session: one line
asks, `↵` ends and saves it (as finishing does; with nothing rated yet it
only leaves, and the session waits on window 6), `esc` keeps going.

The coach strip shows the help level during a step (`◆ coach · help 6`);
`+` and `-` (`C-a +`, `C-a -` while the editor has the keys) move it for
this question only. The level decides how the coach helps (10 while the
daemon hasn't said, or is off):

| Help | It speaks on its own | It says |
|---|---|---|
| 7–10 | after a pause (at most every 20 s) and after every run | the line, what's wrong and why, at most one line of code |
| 3–6 | after a failing run only | a nudge or a question toward the idea, no code |
| 0–2 | never: only when you press `c` | a short answer; at 0, a question back |

`c` works at every level. In the chat before the code, at 7 and up the
coach's first answer also names the edge cases the tests check; at 3 and
below it answers only what you ask. Outside a concept session the coach
speaks as it always has. When the session ends (or is left: quit, another
sitting) with a question rated, the concept's card is reviewed once by the
mean evidence of its questions (the daemon's; rating / 10 with the daemon
off): below .4 again, below .6 hard, below .85 good, else easy. The end
shows the score before and after, the help level now, and when it is due:
30 minutes, then 2 hours, then a day or two (never more than 2 days), and
30 minutes after a lapse.

Once a step's code passes, an interviewer's follow-up may come: "now in
O(log n)", "now recursive", "now without extra space" (written by hand in
`drills/followups/`, each with its own harness). Your code is first run,
silently, on each follow-up it hasn't met: one it already passes shows as
`✓ already: faster` under the run, and is never asked. Then, unless the
question took 5 runs or more to pass or 2 asked hints, one is offered: at a
score of .4 and up the strip says "follow-up · …" at once (`↵` takes it,
`n` declines and goes on); below .4 the key bar shows `f follow-up`
(`C-a f` while the editor has the keys) for when you want it. The daemon
picks which one and words it (its judge, Sonnet, up to 15 s; "thinking of a
follow-up…" meanwhile); off, it is the first one, as written, and the score
counts as 0. One a question below a score of .6, else two; two a session.
Taking it adds **Follow-up 1.** to the prompt, swaps the check for the
follow-up's (your code stays, and so does the coach, which is told the new
tests, in one turn) and runs it at once to show the new cases failing. A
run lists its failing cases first. Passing it may
bring the next one (the tail-recursive one only after the recursive one).
The rating screen lists how each went: already met, passed, not passed, or
declined.

The coach daemon (`coachd/`, Erlang, a waggle log per concept) keeps the
scores. The TUI starts it with the concepts list or the first session
(`coachd/build/erlang-shipment/entrypoint.sh run`, which `make tui` builds
when missing) and sends it every event of a session. `GLEAMDRILL_COACHD=0`
keeps it off, and `GLEAMDRILL_COACHD_CMD` runs another command through
`sh -c` (`node test/fake_coachd.mjs` is a fake). Off, or dead after three
restarts, sessions play as before, the strip says "coach daemon off", the
list shows `—`, and the events go to `coachd/pending.jsonl`, read on its
next start. The daemon writes a page per concept in
`$XDG_DATA_HOME/gleamdrill/memory/<concept>.md`; write in its `## My notes`
section and the coach reads it, with the rest of the page, at the start of
each question (capped at 6,000 characters, your notes always whole).

Before a step's code, the coach asks you to say the problem back and ask
what you'd ask an interviewer: type a line and `↵`, and it answers from the
prompt and the tests, never with the approach. `↵` on an empty line (or
`^d`) opens the code; `esc` skips. It is on in concept sessions and off
elsewhere; `k` and `K` in settings turn it on or off for each. With the
coach off there is no chat.

The cards live in the guest file under `concepts` (the web's import ignores
it), with the scheduler's values: `learningSteps` and `relearningSteps` in
minutes and `maximumDays`, editable there while the app is closed. Each
concept's sessions are recorded in `coach/<concept>.concept.jsonl`, and its
steps' coach events carry the concept's id.

`GLEAMDRILL_COACH=0` turns the coach off. `GLEAMDRILL_COACH_CMD` runs another
command in its place (through `sh -c`), speaking Claude Code's stream-json.

`GLEAMDRILL_PREFIX` sets another prefix, e.g. `GLEAMDRILL_PREFIX=ctrl+g`.

## Where things live

| What | Where |
|---|---|
| Guest progress | `$XDG_DATA_HOME/gleamdrill/guest.json`, a web-app export (each opens in the other's import) |
| Concept cards and their scheduler | the same file, under `concepts` |
| The coach's record | `$XDG_DATA_HOME/gleamdrill/coach/<drill>.jsonl`, and `<concept>.concept.jsonl` per concept |
| The coach daemon's memory pages | `$XDG_DATA_HOME/gleamdrill/memory/<concept>.md` (yours to write in: `## My notes`) |
| Events kept for the coach daemon | `$XDG_DATA_HOME/gleamdrill/coachd/pending.jsonl`, while it is off |
| Sign-in token, last track | `$XDG_CONFIG_HOME/gleamdrill/` |
| Gleam run project | `$XDG_CACHE_HOME/gleamdrill/gleam-run` (the first run fetches the stdlib) |
| Server | `GLEAMDRILL_API`, default `https://gleamdrill.com` |

To sign in, open settings (`C-a 5`) and press `l`. New accounts are made on the
web.

## Layout

```
src/gleamdrill_tui.gleam  main: the game loop over app and view
src/gleamdrill_tui/
  runtime.gleam  a LÖVE-shaped loop on etui's terminal: load, keypressed, received, update, draw, plus effects
  app.gleam      the model, what each action does, tmux's commands, a sitting and grading
  screen.gleam   the screens, by name
  keymap.gleam   every key, by context, with its hint and its help
  view.gleam     drawing: screens, panes, overlays, the tab bar and the key bar
  theme.gleam    the colours by job, at truecolor, 256, 16 or none (NO_COLOR)
  store.gleam    the guest file and the server's API
  coach.gleam    the coach: its state, turns, replies, record (coach_ffi.mjs keeps the process)
  coachd.gleam   the coach daemon's client: its lines, events, pending.jsonl (coachd_ffi.mjs keeps the process)
  concept.gleam  concept cards, their scheduler, the step picker, the concept's record
  run.gleam      the local runners (python3, Node, gleam) and /api/run
  editor.gleam   the built-in editor: lines, a cursor, auto-indent, paste
  keys.gleam     etui's key names to the browser's and back
  sys.gleam      Node: files, processes, HTTP, the clock (sys_ffi.mjs)
dev/runners_check.gleam  every reference solution and every starter through the runners
```

## Tests

- `make tui-test` runs the unit tests: keys, the prefix and command line on a model, the keymap as a table, the built-in editor, run reports, and the guest file round trip.
- `make tui-runners` runs every reference solution through the local runners, then every starter stub, which must fail. It takes a few minutes.
