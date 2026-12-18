# Concepts

A concept is a named idea you study as a short session: three or four small
steps, then a rating of how well you understood it (see `docs/prd/coach.md`).
Each step is an ordinary TypeScript drill under `drills/ts`, usually a
"fix this" or "finish this" piece of a bigger problem.

One file per concept, `drills/concepts/<id>.txt`. The file name is the id.

```
title: Binary search
track: Concepts
group: Concepts
summary: Find a boundary in a sorted range without off-by-one errors.
steps:
  cbs01_fix_never_ends
  cbs02_fix_misses_last
  cbs04_fix_insert_position
  cbs05_finish_min_rotated
```

- `title`, `track` and `summary` come first, one line each, and none may be
  empty. `track` names the catalogue track that lists every step, so the
  steps can be played from it. Today that is `Concepts`
  (`src/gleamdrill/content/problems/concepts.gleam`).
- `group:` is optional: the groups the concepts list shows the concept
  under, separated by commas, such as
  `group: Amplitude Tech Screen, Concepts`. Without it the group is
  `Concepts`. A group only sets how the list is grouped: keep
  `track: Concepts` in every file, because steps are played only through
  that track. A concept in two groups is still one concept with one score.
- `covers:` is optional: the catalogue groups whose drills practise the
  concept when they are played on their own track, not as a concept's
  steps. Each entry is `track / group`, as the catalogue names them, such
  as `covers: Amplitude Tech Screen / Snake`; several are separated by
  commas. A comma starts a new entry only when what follows it has a `/`,
  so `Amplitude Tech Screen / Dedupe, sort, group and sessions` is one
  entry. The track must be a catalogue module's `name` under
  `src/gleamdrill/content/problems/`, that module must name the group, and
  a group may be covered by one concept only.
- A drill played on its track counts towards one concept (the terminal
  app's coach reports it to the coach daemon, and the concept's score and
  card move): the concept whose `steps:` list the drill's stem, or else the
  concept that `covers` the drill's track and group. The Snake idiom drills
  (`amp11`, `amp18` to `amp34`) are in no concept's steps, so they count
  through `covers: Amplitude Tech Screen / Snake`.
- `steps:` is followed by one drill stem per line, indented, easiest first.
  A stem is the file name of the drill's primary solution without `.ts`:
  `drills/ts/solutions/<stem>.ts`, with its harness at
  `drills/ts/harnesses/<stem>.ts`.
- A concept has 4 to 8 steps, so a session has a few to choose from, and
  lists each step once.
- A step belongs to one concept: no stem may appear in two concept files,
  because a step's draft is kept under its stem.
- Blank lines and lines starting with `#` are ignored.

`cd drills && gleam run -m generate` checks every rule above and stops with
the file named when one is broken. It writes
`src/gleamdrill/content/problems/generated/concepts.gleam`:

```gleam
pub type Concept {
  Concept(
    id: String,
    title: String,
    track: String,
    groups: List(String),
    summary: String,
    steps: List(String),
    covers: List(#(String, String)),           // #(track, group)
  )
}

pub fn all() -> List(Concept)                   // in id order
pub fn by_id(id: String) -> Result(Concept, Nil)
pub fn groups() -> List(String)                 // in the order first seen
pub fn in_group(name: String) -> List(Concept)  // in id order
pub fn covering(track: String, group: String) -> Result(Concept, Nil)
```

`cd drills && gleam test` tests the `covers:` reader and its checks
(`src/concept_covers.gleam`).

`embedded_ts.by_stem(stem)` gives a step's starter, harness and solutions,
and `concepts.ref_for(stem)` in the Concepts track module gives the
`ProblemRef` it is played under.

## Writing a step

A new step is a TypeScript drill like any other, with a prefix per concept
(`cll` linked lists, `cbs` binary search, `ctr` trees, `csn` Snake, `cty`
trees and cycles, `crv` recursion over values):

- `ts/starters/<stem>.ts`: the reference with one seeded bug ("fix") or one
  to three key lines replaced by `// TODO: ...` comments ("finish"). It must
  run, and it must fail at least one case: `bun verify_all.ts` checks both.
  A blank must not leave a loop that never ends; the binary search harnesses
  count reads of the input and stop a case after 10000.
- `ts/solutions/<stem>.ts`: the correct reference, and
  `ts/solutions/<stem>__<variant>.ts`: a second approach.
- `ts/harnesses/<stem>.ts`: reuse the harness of the drill the step comes
  from, with every case wrapped in `attempt()` so a crash fails one case
  instead of the run, plus the case that exposes the bug. Write each case
  on one line as `["label", show(expected), attempt(() => call)],`: the
  coach reads the cases in that form.
- `notes/<stem>.txt` and `notes/<stem>__<variant>.txt`: `@kind`, `@big-o`,
  `@order`, and a sentence or two. A fix step's note says what the bug was.
- Starters and solutions are plain JavaScript in `.ts` files; harnesses are
  TypeScript.
- A title starts with "Fix:" or "Finish:" and names the problem. Its prompt
  lives in the Concepts track module.
