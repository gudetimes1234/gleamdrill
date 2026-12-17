//// For the render snapshots: a frame drawn by the real `view.draw` at a given
//// size, written out as plain text, and its looks as a second grid of one
//// letter per cell with a legend.
////
//// Rows are trimmed on the right, so a blank row is an empty line. A wide
//// character fills two columns of the text and two letters of the look grid,
//// so the two grids line up in a monospace font.

import etui/buffer.{type Buffer}
import etui/geometry
import etui/style
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleamdrill_tui/app
import gleamdrill_tui/view

/// The frame's characters, one line per row.
pub fn text(m: app.Model, width: Int, height: Int) -> String {
  let #(buf, _) = view.draw(m, geometry.rect_new(0, 0, width, height))
  grid(buf, width, height)
  |> list.map(fn(row) {
    list.map(row, fn(cell) { cell_text(cell) })
    |> string.concat
    |> string.trim_end
  })
  |> string.join("\n")
}

/// The frame's looks: a letter per cell (`.` for the terminal's own colours
/// on a blank), then a legend of what each letter is, then the cursor.
pub fn looks(m: app.Model, width: Int, height: Int) -> String {
  let #(buf, cursor) = view.draw(m, geometry.rect_new(0, 0, width, height))
  let rows = grid(buf, width, height)
  // Letters in the order the looks first appear, reading the rows.
  let legend =
    list.flatten(rows)
    |> list.filter_map(fn(cell) {
      case plain(cell) {
        True -> Error(Nil)
        False -> Ok(describe(buffer.cell_style(cell)))
      }
    })
    |> list.unique
    |> list.index_map(fn(name, i) { #(name, letter(i)) })
  let lines =
    list.map(rows, fn(row) {
      list.map(row, fn(cell) {
        case plain(cell) {
          True -> "."
          False -> {
            let assert Ok(l) =
              list.key_find(legend, describe(buffer.cell_style(cell)))
            l
          }
        }
      })
      |> string.concat
      |> trim_dots
    })
  let key =
    list.map(legend, fn(pair) { pair.1 <> "  " <> pair.0 })
    |> string.join("\n")
  string.join(lines, "\n")
  <> "\n\n"
  <> key
  <> "\n\ncursor: "
  <> cursor_text(cursor)
}

fn grid(buf: Buffer, width: Int, height: Int) -> List(List(buffer.Cell)) {
  upto(height)
  |> list.map(fn(y) {
    upto(width)
    |> list.map(fn(x) { buffer.get_cell(buf, geometry.Position(x, y)) })
  })
}

/// 0 to n - 1.
fn upto(n: Int) -> List(Int) {
  count_down(n - 1, [])
}

fn count_down(i: Int, acc: List(Int)) -> List(Int) {
  case i < 0 {
    True -> acc
    False -> count_down(i - 1, [i, ..acc])
  }
}

fn cell_text(cell: buffer.Cell) -> String {
  case buffer.is_continuation(cell) {
    True -> ""
    False -> buffer.cell_symbol(cell)
  }
}

/// A blank in the terminal's own colours: nothing to say about its look.
fn plain(cell: buffer.Cell) -> Bool {
  let s = buffer.cell_style(cell)
  string.trim(buffer.cell_symbol(cell)) == ""
  && s.bg == style.Default
  && style.is_none(s.modifier)
}

fn trim_dots(row: String) -> String {
  case string.ends_with(row, ".") {
    True -> trim_dots(string.drop_end(row, 1))
    False -> row
  }
}

fn letter(i: Int) -> String {
  let letters =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    |> string.to_graphemes
  case list.drop(letters, i) {
    [l, ..] -> l
    [] -> "?"
  }
}

fn describe(s: style.Style) -> String {
  let modifiers =
    [
      #(style.bold(), "bold"),
      #(style.dim(), "dim"),
      #(style.italic(), "italic"),
      #(style.underline(), "underline"),
      #(style.reverse(), "reverse"),
      #(style.strikethrough(), "struck"),
      #(style.hidden(), "hidden"),
    ]
    |> list.filter_map(fn(pair) {
      case style.has(s.modifier, pair.0) {
        True -> Ok(pair.1)
        False -> Error(Nil)
      }
    })
  ["fg " <> colour(s.fg), "bg " <> colour(s.bg), ..modifiers]
  |> string.join(" ")
}

fn colour(c: style.Color) -> String {
  case c {
    style.Default -> "default"
    style.Indexed(n) -> "colour" <> int.to_string(n)
    style.Rgb(r, g, b) -> "#" <> hex(r) <> hex(g) <> hex(b)
  }
}

fn hex(n: Int) -> String {
  int.to_base16(n) |> string.lowercase |> string.pad_start(2, "0")
}

fn cursor_text(cursor: Option(geometry.Position)) -> String {
  case cursor {
    Some(p) -> int.to_string(p.x) <> "," <> int.to_string(p.y)
    None -> "none"
  }
}
