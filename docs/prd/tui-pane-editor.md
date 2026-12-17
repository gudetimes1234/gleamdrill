# Terminal app: the editor in the code pane

Tracked as T405. Follows milestone 1 of `docs/prd/tui-navigation.md`.

## What

- `e` opens `$VISUAL` / `$EDITOR` (nvim, vim, helix, anything) inside the
  drill's code pane, on a terminal of its own, instead of taking over the
  whole screen. The prompt and the output stay in view.
- The output pane has a fixed height (`app.output_rows`, 9 rows with its
  border; half the column on a very short screen). The code pane gets the
  rest.
- The prompt folds away to a one-row strip with the drill's title, and the
  code and output take the full width.
- Code in the code pane is coloured: the starter, your draft, the solutions
  and the built-in editor (`E`), with the web editor's tokenizers and its
  Catppuccin colours.

## Why

The user: "The ability to edit and drop into nvim within the pane that the
code shows up. The output's height can be shortened. The prompt should be
collapsible." Leaving the app for the editor hid the prompt, and the output
took more than a third of the column for a few lines of report.

## How

- `pty_ffi.mjs` / `pty.gleam`: node-pty runs the editor on a pseudo-terminal
  sized to the pane; @xterm/headless reads its output. Each frame copies the
  headless terminal's visible cells (characters, 16/256/true colour, bold,
  italic, underline, inverse, dim, strike) into the etui buffer inside the
  pane's border (`term_view.gleam`), and places the cursor there. The
  terminal answers the child's queries (cursor position, device attributes,
  OSC 10/11 colours), so nvim starts without waiting.
- The runtime polls every 16 ms while an editor is live and draws only when
  it drew something (`app.update` asks `pty.take_dirty`). Resizes, zoom and
  folding the prompt resize the pseudo-terminal from `app.drill_layout`, the
  one layout function the view also draws from.
- Keys: etui has already parsed the input into names by the time the app
  sees it, so `term_keys.encode` spells each name back into xterm's bytes
  (characters, Ctrl and Alt, the arrows and the rest with modifiers, F1-F12).
  The arrows follow the application cursor-key mode the child asks for.
  Pastes go in bracketed when the child turned that on.
- Lifecycle: the draft is written to a fresh temp folder; when the editor
  exits, the file is read back through the same `EditorClosed` path as the
  full-screen editor, and the folder is removed. Skipping, grading, ending
  the window, switching track or quitting while it runs keeps what it last
  saved (`:w`) and stops it. `r` runs what it last saved, leaving it open.
  A session never outlives its drill (`app.reap`).
- Colour: `highlight_ffi.mjs` runs CodeMirror's stream tokenizers
  (`@codemirror/legacy-modes`, and the Gleam and Elixir modes now shared with
  the web editor in `src/gleamdrill/platform/stream_modes.mjs`) through
  `@lezer/highlight`, headless, and caches the result per text and language.

## Fallback

Where node-pty doesn't load (no native build, as on Termux) or
`GLEAMDRILL_NO_PTY=1` is set, `e` hands the whole terminal to the editor as
before. node-pty is built by `bun install` (`trustedDependencies`); it needs
a C++ toolchain, make and python3.

## Keys

| Key | Where | Does |
|---|---|---|
| `e` | drill | Opens the editor in the code pane; with it open behind another pane, goes back to it |
| everything | editor in the pane | The editor's, `Ctrl-C` and `?` included |
| `C-a` then a key | editor in the pane | The prefix table as ever: `C-a o` next pane, `C-a z` zoom, `C-a ?` keys, `C-a d` quit |
| `C-a C-a` | editor in the pane | Sends `C-a` to the editor |
| `p` | drill | Folds the prompt away or opens it |
| `C-a P` | anywhere in a drill | The same, also while the editor has the keys |

## Not yet

- The cursor's shape (nvim's bar in insert mode) isn't passed through; the
  outer terminal shows its own.
- Mouse input isn't forwarded to the editor.
