# Follow-ups

A follow-up is what an interviewer adds once you have passed a question:
"now in O(log n)", "now recursive", "now without extra space". Your code
stays, the check grows new cases, and you carry on from there (see
`docs/prd/coach.md`). Follow-ups are written by hand and checked by tests.
A model may pick one and word it, but never writes tests or decides pass or
fail.

One file per drill, `drills/followups/<stem>.txt`, where `<stem>` is a
TypeScript drill (`drills/ts/harnesses/<stem>.ts`). The file holds one or
more blocks, each starting at its `id:` line:

```
id: recursive
kind: recursion
ask: Nice. Now write reverseList so it calls itself, with no loops at all.
needs: none
to: __recursion
from: canonical

id: tail
kind: tail-recursion
ask: Now make every recursive call the very last thing the function does, returned directly. Node doesn't optimise tail calls; this checks the shape.
needs: recursive
to: __tail
from: canonical, __recursion
```

- `id`: unique in the file, using only `a-z`, `0-9` and `-`.
- `kind`: `faster`, `recursion`, `tail-recursion`, `no-extra-space` or
  `new-requirement`.
- `ask`: one or two sentences in the interviewer's voice, on one line. Say
  what is wanted, not how to do it.
- `needs`: the id of an earlier follow-up in the same file that must come
  first, or `none`.
- `to`: the solution variant that must pass every case: `canonical` for
  `ts/solutions/<stem>.ts`, or `__<variant>` for
  `ts/solutions/<stem>__<variant>.ts`.
- `from`: the variants, separated by commas, that each must fail at least
  one follow-up case. They prove the follow-up asks for something new.
- Blank lines and lines starting with `#` are ignored. Blocks stay in the
  order written: the first eligible one is the default pick.

## The harness

Each block has its harness at `drills/ts/followups/<stem>__<id>.ts`. It is a
full copy of the base harness (`drills/ts/harnesses/<stem>.ts`) with new
cases added at the end of `run()`:

- `follow-up: ...` for a case about behaviour, such as a read budget.
- `follow-up style: ...` for a case about the code itself.

Write each new case on one line as `["label", show(expected), attempt(() =>
call)],` so the coach can read it. The app copies only `harness.ts` and
`solution.ts` into a folder and runs them, so the harness can't import a
helper module: paste the checks it needs into the file. The checks so far:

- **Read budget** (`faster`): the input goes through a `Proxy` that counts
  reads of its items (copied from `cbs01_fix_never_ends.ts`) on a big
  input, n = 100,000 for a search, and the case shows `≤ N reads` or the
  actual count. A search's budget is about `4·⌈log2 n⌉ + 8`. Stop a case
  that reads far too much, so a slow answer can't hang the run.
- **`recursion(f, name)`**: the function calls itself, or calls a helper
  declared inside it that calls itself, and has no `for`, `while` or `do`.
- **`tailOnly(f, name)`**: as `recursion`, and every recursive call is
  `return f(...)` (or the body of an arrow function) followed by `;`, a
  line end or `}`. A default accumulator parameter or an inner helper is
  fine. Node doesn't optimise tail calls, so this checks the shape only.
- **`extraSpace(f)`**: shows `none`, or what it found: `new Set`, `new Map`,
  a new array, `push` and other array-building methods, or an array literal
  with items in it. A swap written as `[a, b] = [b, a]` is fine.

The style checks read the function's own code with its comments taken out.
They see only the exported function, so a helper at the top level of the
solution is invisible to them.

## Checks

`cd drills && gleam run -m generate` stops with the file named when the
stem is not a TypeScript drill, a field is missing or empty, an id is used
twice, `needs` is not an earlier id, `to` or `from` names a variant with no
solution file, or a block has no harness (or a harness has no block). It
writes `src/gleamdrill/content/problems/generated/followups.gleam`:

```gleam
pub type Kind {
  Faster
  Recursion
  TailRecursion
  NoExtraSpace
  NewRequirement
}

pub type FollowUp {
  FollowUp(id: String, stem: String, kind: Kind, ask: String, needs: Option(String), harness: String)
}

pub fn all() -> List(FollowUp)                // stems in name order, blocks in file order
pub fn for_stem(stem: String) -> List(FollowUp)
pub fn kind_name(kind: Kind) -> String       // "faster", "tail-recursion", ...
```

`cd drills/ts && bun verify_all.ts` then checks, for every follow-up, that
the harness keeps every case label of the base harness, that the `to`
variant passes every case (the style ones too), and that each `from`
variant fails at least one `follow-up` case.
