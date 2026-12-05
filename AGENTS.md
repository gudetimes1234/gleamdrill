# Working in gleamdrill

Rules for any agent or person changing this repo. `README.md` says what the
product is; `docs/design.md` explains the architecture in full.

## Packages

| Folder | Package | Target | What it is |
|---|---|---|---|
| `src/`, `test/` | `gleamdrill` | JavaScript | the Lustre web app |
| `tui/` | `gleamdrill_tui` | JavaScript (Node 22+) | the terminal app; see `tui/AGENTS.md` |
| `server/` | `server` | Erlang | the Wisp API on Postgres |
| `wire/` | `wire` | both | types and JSON shared by app and server |
| `fsrs/` | `fsrs` | both | the FSRS-6 scheduler |
| `drills/` | `drills` | JavaScript | drill content and its generators |

`wire` and `fsrs` set no target on purpose. A change to either must pass on
Erlang and on JavaScript: `make wire-test`, `make fsrs-test`.

## Toolchain

The Makefile holds the pins: Gleam 1.18.1, bun 1.3.14. CI adds OTP 27 and
Elixir 1.18. `make check-versions` checks every copy of a pin agrees.

If your default Gleam is not 1.18.1, run under the pin rather than upgrading
the project:

```
mise x gleam@1.18.1 erlang@27.3.4.19 elixir@1.18.6-otp-27 rebar@3.28.0 bun@1.3.14 -- <command>
```

## Commands

Run from the repo root.

| To check | Run |
|---|---|
| Web app | `make app-test` |
| Shared packages, both targets | `make fsrs-test` and `make wire-test` |
| Server (no database needed) | `make server-test` |
| Terminal app | `make tui-test` |
| Formatting | `make check-format` |
| Everything, slowly | `make verify` |

After changing a web view, review its snapshots with `gleam run -m birdie`.

## Generated files: never edit by hand

| Files | Regenerate with | Source of truth |
|---|---|---|
| `src/gleamdrill/content/problems/generated/*.gleam` | `make content` | `drills/src/*.gleam`, `drills/harnesses/` |
| `server/src/**/sql.gleam` | `make sql` (needs a database) | the `.sql` files beside them |
| `fsrs/test/vectors.gleam` | `make fsrs-vectors` | py-fsrs |

CI fails when the generated content differs from what `make content` writes.

## Layering

From `docs/design.md`, "Layout" and "Adding a page":

- `content/` and `domain/` are pure and import nothing above `model`.
- A page imports `shared`, `ui/`, `store`, `domain/` and its own folder, never
  another page's update or view. What it needs from elsewhere it asks for
  with a `Change`.
- `store.gleam` is the only module that imports `store/api`, `local`,
  `session` or `legacy`.
- `app.gleam` and `shared/update.gleam` match exhaustively, with no
  catch-all, so a new message cannot compile unrouted.
- FFI `.mjs` files sit beside the one module that declares them.
- On the server, routes are controllers and each concern has one
  `server/study/*` module.

## Gleam style in this repo

- Every module opens with a `////` comment saying what it is for.
- Sections are marked `// --- name ---`.
- Fallible steps chain with `use x <- result.try(...)`.
- Errors are custom types (`ApiError`, `RunError`, `StudyError`), not strings.
- Match exhaustively on message, screen and action types. A `_ ->` arm on one
  of those hides the next variant someone adds.
- Keys are data: a screen's keys are a `List(Binding(msg))`
  (`src/gleamdrill/ui/binding.gleam`) that feeds dispatch, the status bar and
  the help alike. Never describe a key in a second place.
- Tests use gleeunit. The app and the terminal app use the bare `assert`
  expression; the server mostly uses `should`.
- Run `gleam format` on what you touch.

## Tasks and plans

- Work is tracked in tsk. Cite the task id in commit messages (`T303`).
- A larger piece of work gets a PRD in `docs/prd/<slug>.md` first.
