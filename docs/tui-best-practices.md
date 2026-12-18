# Terminal UI practices

What the Bubble Tea and ratatui ecosystems do, and how each rule applies to
`tui/`. Every rule names its source. The last section lists what etui 2.0.0
already ships and what it lacks.

The plan that applies these is `docs/prd/tui-navigation.md`.

## Architecture

- **Every input becomes a named action, and drawing changes nothing.** State
  then has one way to change, and a frame can be drawn twice with the same
  result.
  [ratatui: the Elm architecture](https://ratatui.rs/concepts/application-patterns/the-elm-architecture/)
  - Here: `app.keypressed` resolves a key to a `keymap.Action` and
    `app.perform` runs it. `view.draw` takes the model and returns a buffer.
- **The root handles global keys, then hands the key to whatever has focus.**
  Ticks and resizes go to everything, so a spinner in an unfocused pane keeps
  turning.
  [Building Bubble Tea programs](https://leg100.github.io/en/posts/building-bubbletea-programs/),
  [composable-views example](https://raw.githubusercontent.com/charmbracelet/bubbletea/main/examples/composable-views/main.go)
  - Here: `app.context` says what has the keys (an overlay, a text field, a
    screen, a drill state) and the keymap has one layer per context.
- **Slow work runs as an effect, never inside update or view.** The UI can
  only take input as fast as those two return. Effects finish in any order.
  (same leg100 post)
  - Here: `runtime.Effect`, with results coming back through `app.received`.

## Keys

- **One table of bindings, each carrying its keys and its help text.** The
  help can then never disagree with what the keys do.
  [bubbles/key](https://pkg.go.dev/github.com/charmbracelet/bubbles/key)
  - Here: `tui/src/gleamdrill_tui/keymap.gleam`, one `Row` per line of
    help. The web app does the same with `gleamdrill/ui/binding`. Nothing
    else in `tui/` may name a key.
- **Bindings switch on and off by context, and an inactive one is not
  shown.** "Disabled keybindings won't be activated and won't show up in
  help." (same page)
  - Here: a context's layer holds only the keys that work in it.
- **A one-line help in the footer, the full list on `?`.** The short line
  drops whole entries when the terminal is narrow.
  [bubbles/help](https://pkg.go.dev/github.com/charmbracelet/bubbles/help)
  - Here: one key bar on the bottom row, drawn from the keymap: the
    context's own keys (`Border` rows) first, then a drill's `↵ rate 0-10`,
    `? help` and the way to quit (`Footer` rows). Short of room the least
    wanted go first; `rate` stays longest and `? help` always stays. Everything
    with help text is in the `?` overlay.
- **One layer per context, so a key never has two meanings in one place.**
  yazi keeps separate tables for its manager, input, confirm and help modes.
  [yazi keymap](https://yazi-rs.github.io/docs/configuration/keymap/)
- **Keep the keys people already know.** `j`/`k` and the arrows move, `g`/`G`
  or Home/End jump to the ends, `/` searches, `?` lists keys, Esc backs out
  of whatever is open, `q` and Ctrl-C quit.
  [lazygit config](https://github.com/jesseduffield/lazygit/blob/master/docs/Config.md),
  [bottom usage](https://bottom.pages.dev/stable/usage/general-usage/)
- **A prefix key must show what can follow it.** helix opens an info box
  listing the next keys for each of its prefixes, on by default.
  [helix keymap](https://docs.helix-editor.com/keymap.html),
  [helix editor config (`auto-info`)](https://docs.helix-editor.com/editor.html)
  - Here: the reason the silent `C-a` prefix goes in milestone 2.

## Moving between screens

- **Number keys for a small, fixed set of panels, and for nothing else in
  that place.** lazygit binds `1` to `5` to its panels.
  (lazygit config, `jumpToBlock`)
  - Here: digits switch screens on every list screen; inside a drill, which
    is a mode of its own, `1` to `4` grade.
- **A command line for everything that does not earn a key.** k9s uses `:`
  and a name.
  [k9s commands](https://k9scli.io/topics/commands/)
  - Here: the `:` command line already exists and stays.
- **A tab bar only draws. The app owns which tab is selected.**
  [ratatui Tabs](https://docs.rs/ratatui/latest/ratatui/widgets/struct.Tabs.html)

## Layout

- **Lay out with constraints, not arithmetic:** fixed length, percentage,
  ratio, minimum, maximum and fill, with a rule for where spare space goes.
  [ratatui layout](https://ratatui.rs/concepts/layout/)
  - Here: `etui/geometry.split`, `split_with` (flex and spacing) and
    `split_responsive` (breakpoints).
- **Cap the reading width and centre the content on a wide terminal.** Prose
  stretched over 250 columns is hard to read. glow wraps at a set width.
  [glow](https://github.com/charmbracelet/glow)
- **Change shape with the terminal.** lazygit stacks its panes on a tall
  narrow terminal and can enlarge the focused pane.
  (lazygit config: `portraitMode`, `screenMode`)
- **Key hints go in the footer, never in the pane's text.** Text scrolls
  away; the footer does not. (A pane's bottom border works too, but a bar
  of its own reads better than hints squeezed into every border.)
  [ratatui Block (`title_bottom`)](https://docs.rs/ratatui/latest/ratatui/widgets/struct.Block.html)
- **Blank the area under a popup before drawing it.**
  [ratatui: overwrite regions](https://ratatui.rs/recipes/render/overwrite-regions/)

## Scrolling

- **A viewport is content, an offset and a height, and the offset is clamped
  so the last line can reach the bottom and go no further.**
  [bubbles/viewport](https://pkg.go.dev/github.com/charmbracelet/bubbles/viewport)
- **A scrollbar is computed from the content length, the position and the
  viewport length.** Draw it only when the content overflows.
  [ratatui Scrollbar](https://docs.rs/ratatui/latest/ratatui/widgets/struct.Scrollbar.html)

## Feedback

- **A flash message clears itself after a short time.**
  [bubbles/list (`NewStatusMessage`)](https://pkg.go.dev/github.com/charmbracelet/bubbles/list)
  - Here: `Model.message`, cleared by the next key.
- **A spinner advances on its own tick, so it moves with no input.**
  [bubbles](https://github.com/charmbracelet/bubbles)
  - Here: `app.animating` asks the runtime for frames.

## Look

- **Show focus by the border's shape or weight as well as its colour.** The
  Bubble Tea example swaps a visible border for a hidden one of the same
  size, so nothing moves. (composable-views example)
  - Here: the focused pane's title is a reversed chip, which shows with no
    colour at all; its border is in the accent, the rest dim.
- **Never let colour alone carry a meaning.**
  [WCAG 1.4.1](https://www.w3.org/WAI/WCAG21/Understanding/use-of-color.html)
- **Honour `NO_COLOR`.** [no-color.org](https://no-color.org/)
- **Prefer the terminal's own 16 colours** where they are enough, so the
  user's theme applies; truecolor detection can be wrong.
  - Here: `theme.gleam` names each colour by its job and gives it a value
    at each depth: truecolor (`COLORTERM`), 256 (`TERM` ends in
    `256color`), the terminal's own 16 otherwise, none under `NO_COLOR`.
  [lipgloss](https://github.com/charmbracelet/lipgloss),
  [helix editor config (`true-color`)](https://docs.helix-editor.com/editor.html)

## Testing

- **Snapshot the screen as plain text at fixed sizes.** ratatui renders into
  a fixed-size test backend and compares with a stored snapshot; colour and
  style are not captured, so test those through the model.
  [ratatui: snapshot tests](https://ratatui.rs/recipes/testing/snapshots/)
- **Test key flows by sending keys to the model**, apart from rendering.
  [teatest](https://carlosbecker.com/posts/teatest/)
  - Here: `tui/test/gleamdrill_tui_test.gleam` presses keys;
    `tui/test/keymap_test.gleam` checks the table itself;
    `tui/test/render_snapshots_test.gleam` snapshots the main screens at
    four sizes as text and as a grid of looks.

## What etui 2.0.0 has

etui describes itself as inspired by ratatui. It is vendored in
`vendor/etui` (`VENDORED.md` there lists the changes).

| Need | Bubble Tea / ratatui | etui 2.0.0 | `tui/` today |
|---|---|---|---|
| Constraint layout | ratatui `Layout`, lipgloss `Join*` | `geometry.split`, `split_with`, `split_responsive`, `centered_rect` | uses `split` only |
| Key table with help | bubbles `key` + `help` | `keymap` (one key per binding, no contexts), `widgets/help` | own `keymap.gleam` |
| Focus ring | index over children | `focus.FocusRing` (a list of ids) | own `select_pane` |
| Scrolling text | bubbles `viewport` | `widgets/scroll_view`; `paragraph` has no offset | own `scrolled`, `clamp_scroll` |
| Scrollbar | ratatui `Scrollbar` | `widgets/scrollbar` | own `scrollbar` on the pane's border |
| Tabs, status bar | ratatui `Tabs` | `widgets/tabs`, `widgets/statusbar` | own `tab_bar`, `key_bar` |
| Popup, dialog | ratatui `Clear` + `Block` | `widgets/popup`, `dialog`, `clear` | own `popup` |
| Toast | bubbles list status message | `widgets/notification` | own `message` |
| List, table | bubbles `list`, `table` | `widgets/list`, `table` | own `rows` |
| Text input, editor | bubbles `textinput`, `textarea` | `widgets/input`, `textarea` | own `editor.gleam` |
| Spinner, gauge, sparkline | bubbles, ratatui | present | own `spinner` |
| Effects | Bubble Tea `Cmd` | none | own `runtime.gleam` |
| Key layers, key sequences | yazi, helix | none | own `keymap.gleam` |
| Keys routed to the focused widget | Bubble Tea child `Update` | none | own dispatch |

Two rules follow:

- **Measure before adopting a widget that writes to the buffer.** The TUI
  draws its own panel because etui's `block` sets each border cell on its
  own, which copied the whole frame per cell before etui was vendored with
  a cell store that writes in place (the comment above `framed` in
  `tui/src/gleamdrill_tui/view.gleam`). Run `gleam run -m frame_cost` in
  `tui/` before and after. The geometry functions are plain arithmetic and
  need no measuring.
- **The gaps in the last three rows are what to build here**, and what might
  later go upstream to etui.
