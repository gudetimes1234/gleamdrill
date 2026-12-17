//// The editor in the code pane, drawn: the terminal session's screen, cell
//// for cell, copied into the frame inside the pane's border, and its cursor.

import etui/buffer.{type Buffer}
import etui/geometry.{type Position, type Rect}
import etui/style
import etui/text
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleamdrill_tui/pty

/// Draws session `id` into `area`. The cursor is wanted only while the pane
/// has the keys.
pub fn draw(
  buf: Buffer,
  area: Rect,
  id: Int,
  current: Bool,
) -> #(Buffer, Option(Position)) {
  let snap = pty.snapshot(id)
  let x0 = area.position.x
  let y0 = area.position.y
  let buf =
    snap.rows
    |> list.take(area.size.height)
    |> list.index_fold(buf, fn(buf, runs, y) {
      let #(buf, _) =
        list.fold(runs, #(buf, x0), fn(acc, run) {
          let #(buf, x) = acc
          let width = cells(run.text)
          let room = x0 + area.size.width - x
          case room <= 0 {
            True -> #(buf, x)
            False -> {
              // A frame drawn before the session caught up with a resize.
              let shown = case width > room {
                True -> text.truncate(run.text, room, "")
                False -> run.text
              }
              #(
                buffer.set_string(
                  buf,
                  geometry.Position(x, y0 + y),
                  shown,
                  look(run),
                ),
                x + width,
              )
            }
          }
        })
      buf
    })
  let cursor = case
    current
    && snap.cursor
    && snap.cursor_x < area.size.width
    && snap.cursor_y < area.size.height
  {
    True -> Some(geometry.Position(x0 + snap.cursor_x, y0 + snap.cursor_y))
    False -> None
  }
  #(buf, cursor)
}

/// How many cells a run takes.
fn cells(s: String) -> Int {
  case is_ascii(s) {
    True -> string.byte_size(s)
    False -> text.cell_width(s)
  }
}

@external(javascript, "./sys_ffi.mjs", "isAscii")
fn is_ascii(s: String) -> Bool

pub fn look(run: pty.Run) -> style.Style {
  let modifier =
    [
      #(run.bold, style.bold()),
      #(run.italic, style.italic()),
      #(run.underline, style.underline()),
      #(run.inverse, style.reverse()),
      #(run.dim, style.dim()),
      #(run.struck, style.strikethrough()),
    ]
    |> list.fold(style.none(), fn(acc, pair) {
      case pair.0 {
        True -> style.add(acc, pair.1)
        False -> acc
      }
    })
  style.new(colour(run.fg), colour(run.bg), modifier)
}

pub fn colour(c: pty.Colour) -> style.Color {
  case c {
    pty.DefaultColour -> style.Default
    pty.Palette(n) -> style.Indexed(n)
    pty.Rgb(r, g, b) -> style.Rgb(r, g, b)
  }
}
