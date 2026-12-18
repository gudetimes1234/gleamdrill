//// How long one frame takes to build, per screen: `gleam run -m frame_cost`.
////
//// The list screens draw the user's own data at 120x32. The drill (prompt,
//// code, a failing run and a coach hint) and the drill with an nvim-like
//// editor in its code pane are drawn from a fixed guest track at 120x40 and
//// 200x60. The editor is a real terminal session that `cat` fills with a
//// screen of coloured runs, as `term_view` draws nvim.

import etui/geometry
import gleam/float
import gleam/int
import gleam/io
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/pty
import gleamdrill_tui/screen
import gleamdrill_tui/store
import gleamdrill_tui/sys
import gleamdrill_tui/view

@external(javascript, "./frame_cost_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./frame_cost_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

@external(javascript, "./frame_cost_ffi.mjs", "exit")
fn exit(code: Int) -> Nil

@external(javascript, "./frame_cost_ffi.mjs", "nvimScreen")
fn nvim_screen(cols: Int, rows: Int) -> String

const sizes = [#(120, 40), #(200, 60)]

pub fn main() -> Promise(Nil) {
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
    time(name, 20, app.Model(..m, screen: to), area)
  })
  time("concepts", 20, app.Model(..m, concepts: Some(0)), area)
  // The drill from a fixed guest track, in a folder of its own, with no
  // coach or daemon started.
  set_env("XDG_DATA_HOME", sys.temp_dir("frame-cost-data-"))
  set_env("XDG_CONFIG_HOME", sys.temp_dir("frame-cost-config-"))
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACHD", "0")
  let drill = drill()
  list.each(sizes, fn(size) {
    time(
      "drill " <> size_name(size),
      50,
      drill,
      geometry.rect_new(0, 0, size.0, size.1),
    )
  })
  case pty.available() {
    False -> {
      io.println("nvim pane: skipped, " <> pty.unavailable_reason())
      promise.resolve(Nil)
    }
    True -> {
      use _ <- promise.map(nvim_panes(drill, sizes))
      exit(0)
    }
  }
}

fn nvim_panes(m: app.Model, sizes: List(#(Int, Int))) -> Promise(Nil) {
  case sizes {
    [] -> promise.resolve(Nil)
    [size, ..rest] -> {
      use _ <- promise.await(nvim_pane(m, size))
      nvim_panes(m, rest)
    }
  }
}

/// The drill with a terminal session in its code pane, sized to the pane.
fn nvim_pane(m: app.Model, size: #(Int, Int)) -> Promise(Nil) {
  let screen = geometry.rect_new(0, 0, size.0, size.1)
  let body = app.body(screen)
  let assert Some(s) = m.sitting
  let s = app.Sitting(..s, pane: app.CodePane)
  let m = app.Model(..m, sitting: Some(s))
  let assert Ok(code) =
    list.key_find(app.layout(m, s, body).panes, app.CodePane)
  let inner = app.term_area(code)
  let file = nvim_screen(inner.size.width, inner.size.height)
  let assert Ok(id) =
    pty.spawn(
      "/bin/sh",
      ["-c", "cat \"$0\"; exec sleep 60", file],
      cwd: ".",
      cols: inner.size.width,
      rows: inner.size.height,
      on_exit: fn(_, _) { Nil },
    )
  // Time for the screen to reach the session's terminal.
  use _ <- promise.map(sleep(500))
  let s = app.Sitting(..s, term: Some(app.Term(id, "", file, "nvim", "")))
  time(
    "drill + nvim pane " <> size_name(size),
    50,
    app.Model(..m, sitting: Some(s)),
    screen,
  )
  pty.kill(id)
}

fn time(name: String, frames: Int, m: app.Model, area: geometry.Rect) -> Nil {
  let start = sys.now_ms()
  list.each(list.repeat(Nil, frames), fn(_) { view.draw(m, area) })
  let each = int.to_float(sys.now_ms() - start) /. int.to_float(frames)
  io.println(
    name
    <> ": "
    <> float.to_string(float.to_precision(each, 1))
    <> " ms a frame",
  )
}

fn size_name(size: #(Int, Int)) -> String {
  int.to_string(size.0) <> "x" <> int.to_string(size.1)
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

/// A drill with its prompt, its code, a run with a failing case and a coach
/// hint on the strip, as in the render snapshots.
fn drill() -> app.Model {
  let m =
    app.new(store.empty_guest(), False, app.default_prefix)
    |> app.open_guest("NeetCode 150")
    |> press(["s", "enter"])
  let assert Some(s) = m.sitting
  let run =
    web.Ran(
      web.Cases([
        web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
        web.CaseResult(label: "two", expected: "2", actual: "3", passed: False),
      ]),
      "",
    )
  let m = app.received(m, app.RunFinished(s.run_id, run)).0
  let said =
    coach.Said(
      coach.Reply(
        coach.Hint,
        Some(3),
        "The second case expects 2: check what the loop returns when the target is not found.",
      ),
      False,
      0,
    )
  app.Model(
    ..m,
    coach: coach.Coach(..m.coach, process: coach.Running(424_242), said: [said]),
    message: None,
  )
}
