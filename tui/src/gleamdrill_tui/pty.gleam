//// A terminal inside a pane: a child process on a pseudo-terminal, read by
//// an off-screen terminal emulator, so the drill's code pane can show an
//// editor (nvim, or whatever `$EDITOR` is) and take its keys.
////
//// node-pty and @xterm/headless do the work, from `pty_ffi.mjs`. Where they
//// don't load (no native build, as on Termux, or `GLEAMDRILL_NO_PTY=1`),
//// `available` is False and the editor takes the whole terminal instead.

import gleam/list
import gleam/string
import gleamdrill_tui/theme

/// Whether node-pty and @xterm/headless loaded.
@external(javascript, "./pty_ffi.mjs", "available")
pub fn available() -> Bool

/// Why they didn't, or "" when they did.
@external(javascript, "./pty_ffi.mjs", "unavailableReason")
pub fn unavailable_reason() -> String

@external(javascript, "./pty_ffi.mjs", "spawn")
fn spawn_ffi(
  program: String,
  args: List(String),
  cwd: String,
  cols: Int,
  rows: Int,
  colours: #(String, String),
  on_exit: fn(Int, Int) -> Nil,
) -> Result(Int, String)

/// Starts `program args` on a terminal `cols` by `rows`, with the user's
/// environment and `TERM=xterm-256color`. The id names the session from
/// then on. `on_exit(id, code)` is called once the program is gone. A
/// question for the terminal's colours (nvim's, for its background) is
/// answered with `theme.terminal_colours`.
pub fn spawn(
  program: String,
  args: List(String),
  cwd cwd: String,
  cols cols: Int,
  rows rows: Int,
  on_exit on_exit: fn(Int, Int) -> Nil,
) -> Result(Int, String) {
  spawn_ffi(program, args, cwd, cols, rows, theme.terminal_colours(), on_exit)
}

/// `command file` through the shell, as `$EDITOR` may be a word list
/// (`code -w`). The file goes in as `$1`, so no quoting can go wrong.
pub fn spawn_editor(
  command: String,
  file: String,
  cwd cwd: String,
  cols cols: Int,
  rows rows: Int,
  on_exit on_exit: fn(Int, Int) -> Nil,
) -> Result(Int, String) {
  spawn_editor_with(command, [], file, cwd:, cols:, rows:, on_exit:)
}

/// The same, with `extra` arguments before the file (nvim's `-c`, say),
/// passed as they are, unquoted by anyone.
pub fn spawn_editor_with(
  command: String,
  extra: List(String),
  file: String,
  cwd cwd: String,
  cols cols: Int,
  rows rows: Int,
  on_exit on_exit: fn(Int, Int) -> Nil,
) -> Result(Int, String) {
  spawn(
    "/bin/sh",
    ["-c", "exec " <> command <> " \"$@\"", "sh", ..list.append(extra, [file])],
    cwd:,
    cols:,
    rows:,
    on_exit:,
  )
}

/// Bytes to the program, as they are.
@external(javascript, "./pty_ffi.mjs", "write")
pub fn write(id: Int, data: String) -> Nil

/// A key's bytes (`term_keys.encode`), with the arrows in the cursor-key
/// mode the program asked for.
@external(javascript, "./pty_ffi.mjs", "sendKey")
pub fn send_key(id: Int, data: String) -> Nil

/// Pasted text, bracketed if the program asked for that.
@external(javascript, "./pty_ffi.mjs", "paste")
pub fn paste(id: Int, text: String) -> Nil

/// Makes the terminal `cols` by `rows`; nothing if it is already.
@external(javascript, "./pty_ffi.mjs", "resize")
pub fn resize(id: Int, cols: Int, rows: Int) -> Nil

/// Ends the program, if it still runs, and forgets the session.
@external(javascript, "./pty_ffi.mjs", "kill")
pub fn kill(id: Int) -> Nil

/// Whether the screen changed since this was last asked: a frame is due.
@external(javascript, "./pty_ffi.mjs", "takeDirty")
pub fn take_dirty(id: Int) -> Bool

/// Whether the program still runs.
@external(javascript, "./pty_ffi.mjs", "isLive")
pub fn is_live(id: Int) -> Bool

/// A colour as the terminal holds it.
pub type Colour {
  DefaultColour
  /// 0..255: the 16 ANSI colours, then the 256-colour cube and greys.
  Palette(Int)
  Rgb(Int, Int, Int)
}

/// A run of cells in one look.
pub type Run {
  Run(
    text: String,
    fg: Colour,
    bg: Colour,
    bold: Bool,
    italic: Bool,
    underline: Bool,
    inverse: Bool,
    dim: Bool,
    struck: Bool,
  )
}

/// What the terminal shows: its rows, as runs, and its cursor.
pub type Snapshot {
  Snapshot(rows: List(List(Run)), cursor_x: Int, cursor_y: Int, cursor: Bool)
}

@external(javascript, "./pty_ffi.mjs", "snapshot")
fn snapshot_ffi(
  id: Int,
) -> #(List(List(#(String, Int, Int, Int))), Int, Int, Bool)

pub fn snapshot(id: Int) -> Snapshot {
  let #(rows, x, y, visible) = snapshot_ffi(id)
  Snapshot(
    rows: list.map(rows, fn(row) { list.map(row, run) }),
    cursor_x: x,
    cursor_y: y,
    cursor: visible,
  )
}

fn run(raw: #(String, Int, Int, Int)) -> Run {
  let #(text, fg, bg, flags) = raw
  let on = fn(bit) { flags / bit % 2 == 1 }
  Run(
    text:,
    fg: colour(fg),
    bg: colour(bg),
    bold: on(1),
    italic: on(2),
    underline: on(4),
    inverse: on(8),
    dim: on(16),
    struck: on(32),
  )
  |> fn(r) {
    // Invisible text: drawn as spaces in its colours.
    case on(64) {
      True -> Run(..r, text: blank(r.text))
      False -> r
    }
  }
}

fn blank(text: String) -> String {
  string.repeat(" ", string.length(text))
}

/// -1 the default, 0..255 the palette, 0x1000000 + rgb true colour.
pub fn colour(code: Int) -> Colour {
  case code {
    _ if code < 0 -> DefaultColour
    _ if code < 256 -> Palette(code)
    _ -> {
      let rgb = code - 0x1000000
      Rgb(rgb / 65_536 % 256, rgb / 256 % 256, rgb % 256)
    }
  }
}
