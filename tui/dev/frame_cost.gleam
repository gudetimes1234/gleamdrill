//// How long one frame takes to build, per screen: `gleam run -m frame_cost`.

import etui/geometry
import gleam/int
import gleam/io
import gleam/list
import gleamdrill_tui/app
import gleamdrill_tui/screen
import gleamdrill_tui/sys
import gleamdrill_tui/view

pub fn main() -> Nil {
  let #(m, _) = app.load()
  let area = geometry.rect_new(0, 0, 120, 32)
  let screens = [
    #("study", screen.Study),
    #("browse", screen.Browse),
    #("queue", screen.Queue),
    #("stats", screen.Stats),
    #("settings", screen.Settings),
  ]
  list.each(screens, fn(entry) {
    let #(name, to) = entry
    let m = app.Model(..m, screen: to)
    let start = sys.now_ms()
    list.each(list.repeat(Nil, 20), fn(_) { view.draw(m, area) })
    io.println(
      name
      <> ": "
      <> int.to_string({ sys.now_ms() - start } / 20)
      <> " ms a frame",
    )
  })
}
