//// The vendored etui's buffer (`vendor/etui`) writes the newest buffer in
//// place on JavaScript. These check that buffers are still values: an old
//// buffer reads as it was whatever is written after it, and `==` compares
//// cells.

import etui/buffer.{type Buffer}
import etui/geometry.{Position}
import etui/style
import gleam/list
import gleam/string

fn blank(w: Int, h: Int) -> Buffer {
  buffer.buffer_new(geometry.rect_new(0, 0, w, h))
}

fn text(buf: Buffer) -> String {
  let area = buffer.area(buf)
  list.map(upto(area.size.height), fn(y) {
    list.map(upto(area.size.width), fn(x) {
      buffer.cell_symbol(buffer.get_cell(buf, Position(x, y)))
    })
    |> string.concat
  })
  |> string.join("|")
}

fn upto(n: Int) -> List(Int) {
  case n <= 0 {
    True -> []
    False -> list.append(upto(n - 1), [n - 1])
  }
}

fn write(buf: Buffer, x: Int, y: Int, s: String) -> Buffer {
  buffer.set_string(buf, Position(x, y), s, style.default_style())
}

pub fn an_old_buffer_keeps_its_cells_test() -> Nil {
  let b0 = blank(4, 2)
  let b1 = write(b0, 0, 0, "ab")
  let b2 = write(b1, 1, 0, "XY")
  let b3 = buffer.clear(b2, geometry.rect_new(0, 0, 1, 1))
  // Newest first, then the old ones, out of order.
  assert text(b3) == " XY |    "
  assert text(b1) == "ab  |    "
  assert text(b0) == "    |    "
  assert text(b2) == "aXY |    "
  assert text(b3) == " XY |    "
}

pub fn two_writes_to_one_buffer_branch_test() -> Nil {
  let b0 = write(blank(3, 1), 0, 0, "abc")
  let left = write(b0, 0, 0, "L")
  let right = write(b0, 2, 0, "R")
  let cell = buffer.set_cell(b0, Position(1, 0), buffer.empty_cell())
  assert text(left) == "Lbc"
  assert text(right) == "abR"
  assert text(cell) == "a c"
  assert text(b0) == "abc"
  // Writing on after a branch leaves the others alone too.
  let left2 = write(left, 1, 0, "M")
  assert text(left2) == "LMc"
  assert text(left) == "Lbc"
  assert text(right) == "abR"
}

pub fn blit_and_restyle_keep_their_source_test() -> Nil {
  let src = write(blank(3, 1), 0, 0, "xyz")
  let dst = write(blank(3, 2), 0, 1, "abc")
  let out = buffer.blit(dst, src, geometry.rect_new(0, 0, 3, 1), Position(0, 0))
  assert text(out) == "xyz|abc"
  assert text(dst) == "   |abc"
  // From a buffer into itself.
  let self =
    buffer.blit(out, out, geometry.rect_new(0, 1, 2, 1), Position(1, 0))
  assert text(self) == "xab|abc"
  assert text(out) == "xyz|abc"
  let bold = style.new(style.Default, style.Default, style.bold())
  let styled = buffer.set_style(out, geometry.rect_new(0, 0, 1, 1), bold)
  assert buffer.cell_style(buffer.get_cell(styled, Position(0, 0)))
    == style.resolve(bold)
  assert buffer.cell_style(buffer.get_cell(out, Position(0, 0)))
    == style.resolve(style.default_style())
}

pub fn a_long_run_of_writes_keeps_every_buffer_test() -> Nil {
  // Far more writes than cells, so the store starts afresh on the way.
  let b0 = blank(2, 1)
  let versions =
    list.fold(upto(40), [b0], fn(acc, i) {
      let assert [last, ..] = acc
      let letter = case i % 2 {
        0 -> "a"
        _ -> "b"
      }
      [write(last, i % 2, 0, letter), ..acc]
    })
    |> list.reverse
  assert text(b0) == "  "
  let assert [_, first, second, ..] = versions
  assert text(first) == "a "
  assert text(second) == "ab"
  let assert Ok(last) = list.last(versions)
  assert text(last) == "ab"
}

pub fn equal_cells_make_equal_buffers_test() -> Nil {
  let a = write(write(blank(3, 1), 0, 0, "abc"), 0, 0, "x")
  let b = write(blank(3, 1), 0, 0, "xbc")
  let old = write(blank(3, 1), 0, 0, "abc")
  let _newer = write(old, 2, 0, "Q")
  assert a == b
  assert a != old
  assert old == write(blank(3, 1), 0, 0, "abc")
}

pub fn strings_split_into_graphemes_as_before_test() -> Nil {
  let buf = write(blank(6, 1), 0, 0, "a\r\nbe\u{301}")
  let cells =
    list.map(upto(4), fn(x) {
      buffer.cell_symbol(buffer.get_cell(buf, Position(x, 0)))
    })
  assert cells == ["a", "\r\n", "b", "e\u{301}"]
  let wide = write(blank(4, 1), 0, 0, "x中y")
  assert buffer.is_continuation(buffer.get_cell(wide, Position(2, 0)))
  assert buffer.cell_symbol(buffer.get_cell(wide, Position(3, 0))) == "y"
}
