# Concepts

A concept is a named idea you study as a short session: three or four small
steps, then a rating of how well you understood it (see `docs/prd/coach.md`).
Each step is an ordinary TypeScript drill under `drills/ts`, usually a
"fix this" or "finish this" piece of a bigger problem.

One file per concept, `drills/concepts/<id>.txt`. The file name is the id.

```
title: Binary search
track: Concepts
summary: Find a boundary in a sorted range without off-by-one errors.
steps:
  cbs01_fix_never_ends
  cbs02_fix_misses_last
  cbs03_finish_first_position
  cbs04_fix_insert_position
```

- `title`, `track` and `summary` come first, one line each, and none may be
  empty. `track` names the catalogue track that lists every step, so the
  steps can be played from it. Today that is `Concepts`
  (`src/gleamdrill/content/problems/concepts.gleam`).
- `steps:` is followed by one drill stem per line, indented, easiest first.
  A stem is the file name of the drill's primary solution without `.ts`:
  `drills/ts/solutions/<stem>.ts`, with its harness at
  `drills/ts/harnesses/<stem>.ts`.
- A concept has 4 to 8 steps, so a session has a few to choose from, and
  lists each step once.
- Blank lines and lines starting with `#` are ignored.

`cd drills && gleam run -m generate` checks every rule above and stops with
the file named when one is broken. It writes
`src/gleamdrill/content/problems/generated/concepts.gleam`:

```gleam
pub type Concept {
  Concept(id: String, title: String, track: String, summary: String, steps: List(String))
}

pub fn all() -> List(Concept)
pub fn by_id(id: String) -> Result(Concept, Nil)
```

`embedded_ts.by_stem(stem)` gives a step's starter, harness and solutions,
and `concepts.ref_for(stem)` in the Concepts track module gives the
`ProblemRef` it is played under.

## Writing a step

A new step is a TypeScript drill like any other, with a prefix per concept
(`cll` linked lists, `cbs` binary search, `ctr` trees, `csn` Snake):

- `ts/starters/<stem>.ts`: the reference with one seeded bug ("fix") or one
  to three key lines replaced by `// TODO: ...` comments ("finish"). It must
  run, and it must fail at least one case: `bun verify_all.ts` checks both.
  A blank must not leave a loop that never ends; the binary search harnesses
  count reads of the input and stop a case after 10000.
- `ts/solutions/<stem>.ts`: the correct reference, and
  `ts/solutions/<stem>__<variant>.ts`: a second approach.
- `ts/harnesses/<stem>.ts`: reuse the harness of the drill the step comes
  from, with every case wrapped in `attempt()` so a crash fails one case
  instead of the run, plus the case that exposes the bug.
- `notes/<stem>.txt` and `notes/<stem>__<variant>.txt`: `@kind`, `@big-o`,
  `@order`, and a sentence or two. A fix step's note says what the bug was.
- Starters and solutions are plain JavaScript in `.ts` files; harnesses are
  TypeScript.
- A title starts with "Fix:" or "Finish:" and names the problem. Its prompt
  lives in the Concepts track module.
