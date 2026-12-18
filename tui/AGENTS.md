# Working in tui/

The terminal app: the web app's catalogue and scheduler, drawn with etui and
run by Node 22+. The root `AGENTS.md` applies too. `README.md` here lists the
keys and the files; `../docs/tui-best-practices.md` gives the reasons behind
the rules below; `../docs/prd/tui-navigation.md` is the plan in progress.

## Checks

`tui/` is outside CI and outside `make check-format`, so nothing else catches
a break here. Before handing work back, in `tui/`:

```
gleam build                          # no warnings
gleam test
gleam format --check src test dev
gleam run -m frame_cost              # milliseconds a frame, per screen
```

`gleam test` includes the render snapshots (`test/render_snapshots_test.gleam`):
the main screens at 40x20, 80x24, 120x40 and 200x60, as text and as a grid of
looks, in `test/birdie_snapshots/`. A changed frame fails and leaves a `.new`
file. Review with `gleam run --target javascript -m birdie` (the target flag
is needed), or `... -m birdie accept` once every change is meant.

To see it: `make tui` from the repo root, in a real terminal.

## How it is put together

| Module | Job |
|---|---|
| `runtime.gleam` | the loop: keys in, effects out, a frame when something changed |
| `app.gleam` | the model and everything a key or a result does to it |
| `screen.gleam` | the `Screen` type |
| `keymap.gleam` | every key, by context, with its help text |
| `view.gleam` | the model drawn into a buffer; `clamp_scroll` keeps scrolls in range |
| `theme.gleam` | the colours by job, at the terminal's depth |
| `editor.gleam` | the built-in code editor |
| `run.gleam`, `store.gleam`, `sys.gleam` | runners, the API and guest file, the OS |

It imports the web app's DOM-free modules from `..` as a path dependency:
the catalogue, the scheduler glue, and `gleamdrill/ui/tmux/*` (the `:`
command language and the prefix table). Those are shared with the web app.
Read them; change them only when the web app should change too.

## Rules

- **Every key lives in `keymap.gleam`.** A key belongs to a `Row` in one
  context's layer. `app.keypressed` resolves it to an `Action` and
  `app.perform` runs it. The key bar's hints and the `?` help are drawn
  from the same layers, so do not write a key's
  name anywhere else: not in `view.gleam`, not in a message string. Use
  `keymap.key_for` when a sentence must name a key.
- **A key has one meaning per context.** `keymap_test` fails if a key is
  bound twice in one layer.
- **Text fields get their layer and nothing more.** The command line, the
  sign-in form, the browse filter and the editor bind only their control
  keys; every other key is typed. Never merge the screen keys into them.
- **Screen switching uses digits only.** Letters stay free for a screen's
  own keys and for quiz answers `a` to `d`.
- **No key hints in a pane's content or on its border.** Content scrolls.
  A row's `place` puts its hint in the key bar on the bottom row: `Border`
  rows first (the context's own keys), then `Footer` rows (grades, `? help`,
  quit).
- **No colour by value.** Ask `theme` for a token's style (`theme.fg(t,
  theme.Dim)`); it knows the terminal's depth and `NO_COLOR`. A meaning
  never rests on colour alone: a mark, a word, bold or a reversed chip
  says it too. The snapshots pin the truecolor theme and snap the drill and
  study at 256, 16 and no colour.
- **Sizes come from the breakpoints in `app`** (`phone_width`,
  `beside_width`, `wide_width`, `prompt_width`, `drill_width`); `app.body`
  is the screen less the tab bar and the key bar, and the editor's
  terminal is sized from it.
- **Screens are `Screen` values, never numbers.** `view.draw` and
  `app.page_context` match on them exhaustively, so a new screen cannot
  compile undrawn or without keys.
- **`perform` has no catch-all arm**, so a new `Action` cannot compile
  unhandled.
- **Drawing changes nothing.** `view.draw` reads the model and returns a
  buffer.

## etui

Version 2.0.0, vendored in `../vendor/etui` (a path dependency). Its
`VENDORED.md` lists what differs from the hex package: on JavaScript a
buffer write costs the cells written, not a copy of the whole frame.

- **Used:** `backend`, `buffer`, `geometry`, `style`, `terminal`, `text`.
- **There but unused:** `keymap`, `focus`, `keys`, and widgets including
  `tabs`, `statusbar`, `popup`, `dialog`, `notification`, `list`, `table`,
  `scroll_view`, `scrollbar`, `input`, `textarea`, `spinner`.
- **Free to adopt:** anything in `geometry` (`split_with`,
  `split_responsive`, `centered_rect`). It is arithmetic.
- **Measure first:** any widget that writes to the buffer. `view.framed` is
  hand-drawn because, before etui was vendored, `block` copied the whole
  frame for each border cell. Compare `gleam run -m frame_cost` before and
  after.
- **Not in etui:** key layers and key sequences, routing keys to the focused
  widget, a scroll offset on `paragraph`, effects.

## Tests

- `test/gleamdrill_tui_test.gleam` presses keys on a model and asserts on the
  model. Add a test there for any new key flow.
- `test/keymap_test.gleam` checks the table: no duplicate keys, every help
  row resolves, text fields type their keys.
- `test/render_snapshots_test.gleam` snapshots the main screens (see Checks).
- `test/concept_home_test.gleam` presses the rating picker's keys and
  plays a session with the fake daemon for the concepts screen's history.
- `test/etui_buffer_test.gleam` checks the vendored etui's buffers are still
  values: an old buffer reads as it was after later writes.
- Tests use the bare `assert` expression.
