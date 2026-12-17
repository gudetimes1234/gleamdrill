//// Render snapshots: the main screens drawn by the real `view.draw` at a
//// phone's 40x20, 80x24, 120x40 and 200x60, as plain text and as a grid of
//// looks (`screen_text`). They are the baseline a change to the look is
//// reviewed against.
////
//// A changed frame fails its test and leaves a `.new` file in
//// `birdie_snapshots/`. Review them with `gleam run -m birdie` (or accept
//// every one with `gleam run -m birdie accept`).
////
//// The fixtures are fixed: an empty guest file, a fixed clock, the spinner at
//// its first frame, a fresh data folder per fixture (no concept record from
//// another test), and no coach or coach daemon (the test run turns them
//// off), only a coach reply put in the model by hand.

import birdie
import concepts_list
import etui/geometry
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/time/timestamp
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/runtime
import gleamdrill_tui/screen
import gleamdrill_tui/store
import gleamdrill_tui/sys
import gleamdrill_tui/theme
import gleamdrill_tui/view
import screen_text

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "getEnv")
fn get_env(name: String) -> String

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "attempt")
fn attempt(f: fn() -> Nil) -> Result(Nil, String)

/// Every snapshot is tried before the test fails, so one run leaves a
/// `.new` file for each changed frame.
fn all_of(snaps: List(fn() -> Nil)) -> Nil {
  let failed = list.filter(snaps, fn(snap) { attempt(snap) != Ok(Nil) })
  assert failed == []
}

const sizes = [#(40, 20), #(80, 24), #(120, 40), #(200, 60)]

/// The app's own prefix, so the keys shown are the ones a user sees.
const prefix = "ctrl+a"

/// 2026-12-01 00:00 UTC.
const clock = 1_796_083_200

fn snap_all(name: String, m: app.Model) -> Nil {
  list.flat_map(sizes, fn(size) {
    let #(w, h) = size
    let label = name <> " " <> int.to_string(w) <> "x" <> int.to_string(h)
    [
      fn() { screen_text.text(m, w, h) |> birdie.snap(label) },
      fn() { screen_text.looks(m, w, h) |> birdie.snap(label <> " looks") },
    ]
  })
  |> all_of
}

/// Builds the fixture with its own empty data and config folders (opening a
/// track writes the config's `track`), then puts the test run's back.
fn fixture(build: fn() -> app.Model) -> app.Model {
  let data_before = get_env("XDG_DATA_HOME")
  let config_before = get_env("XDG_CONFIG_HOME")
  let data = sys.temp_dir("gleamdrill-snapshot-data-")
  let config = sys.temp_dir("gleamdrill-snapshot-config-")
  set_env("XDG_DATA_HOME", data)
  set_env("XDG_CONFIG_HOME", config)
  let m = build()
  // Nothing a fixture started is left for another test to receive.
  let _ = runtime.take_posted()
  set_env("XDG_DATA_HOME", data_before)
  set_env("XDG_CONFIG_HOME", config_before)
  sys.remove_dir(data)
  sys.remove_dir(config)
  // The truecolor theme, whatever terminal runs the tests.
  app.Model(..m, theme: theme.new(theme.TrueColor))
}

/// The looks at the other depths, at one size: what a 256- or 16-colour
/// terminal draws, and `NO_COLOR`'s weights and marks.
fn snap_depths(name: String, m: app.Model) -> Nil {
  list.each(
    [
      #("256", theme.Ansi256),
      #("16", theme.Ansi16),
      #("no colour", theme.NoColor),
    ],
    fn(pair) {
      let m = app.Model(..m, theme: theme.new(pair.1))
      screen_text.looks(m, 80, 24)
      |> birdie.snap(name <> " 80x24 looks " <> pair.0)
    },
  )
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

/// The guest's NeetCode 150 track, with the starter set queued, on a fixed
/// clock.
fn studying() -> app.Model {
  let m =
    app.new(store.empty_guest(), False, prefix)
    |> app.open_guest("NeetCode 150")
    |> press(["s"])
  app.Model(
    ..m,
    clock: 0,
    shared: web.Model(..m.shared, now: timestamp.from_unix_seconds(clock)),
  )
}

pub fn study_screen_test() -> Nil {
  let m = fixture(studying)
  snap_all("study", m)
  snap_depths("study", m)
}

pub fn concepts_list_test() -> Nil {
  fixture(fn() { studying() |> press(["c"]) })
  |> snap_all("concepts", _)
}

pub fn browse_screen_test() -> Nil {
  fixture(fn() { app.Model(..studying(), screen: screen.Browse) })
  |> snap_all("browse", _)
}

pub fn help_overlay_test() -> Nil {
  fixture(fn() { studying() |> press(["?"]) })
  |> snap_all("help", _)
}

/// A drill with its prompt, its code, a run with a failing case, and a coach
/// hint on the strip.
pub fn drill_screen_test() -> Nil {
  fixture(fn() {
    let m = studying() |> press(["enter"])
    let assert Some(s) = m.sitting
    let run =
      web.Ran(
        web.Cases([
          web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
          web.CaseResult(
            label: "two",
            expected: "2",
            actual: "3",
            passed: False,
          ),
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
      coach: coach.Coach(..m.coach, process: coach.Running(424_242), said: [
        said,
      ]),
    )
  })
  |> fn(m) {
    snap_all("drill", m)
    snap_depths("drill", m)
  }
}

/// A concept session's question, passed, asking how well it is understood.
pub fn concept_rating_test() -> Nil {
  fixture(fn() {
    let m =
      studying() |> concepts_list.pick("binary-search") |> press(["enter"])
    let assert Some(s) = m.sitting
    let passed =
      web.Ran(
        web.Cases([
          web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
        ]),
        "",
      )
    app.received(m, app.RunFinished(s.run_id, passed)).0
    |> press(["n"])
  })
  |> snap_all("rating", _)
}

/// A drill with more code and more report than its panes hold: a long line
/// of code wraps beside its number, and the output, scrolled down past its
/// end, stops at its last line with a scrollbar.
fn overflowing() -> app.Model {
  let m = studying() |> press(["enter"])
  let assert Some(s) = m.sitting
  let long =
    "    seen = {value: index for index, value in enumerate(nums) if value is not None and index >= 0}"
  let code =
    ["def containsDuplicate(nums):", long, ..list.repeat("    pass", 24)]
    |> string.join("\n")
  let cases =
    list.map(list.repeat(Nil, 12), fn(_) {
      web.CaseResult(
        label: "case",
        expected: "True",
        actual: "False",
        passed: False,
      )
    })
  let m =
    app.received(m, app.RunFinished(s.run_id, web.Ran(web.Cases(cases), ""))).0
  let assert Some(s) = m.sitting
  let m =
    app.Model(
      ..m,
      sitting: Some(app.Sitting(..s, draft: code, pane: app.OutputPane)),
    )
  let screen = geometry.rect_new(0, 0, 80, 24)
  list.fold(list.repeat("j", 80), m, fn(m, key) {
    view.clamp_scroll(app.keypressed(m, key).0, screen)
  })
}

pub fn drill_overflowing_test() -> Nil {
  let m = fixture(overflowing)
  [#(80, 24), #(120, 40)]
  |> list.flat_map(fn(size) {
    let #(w, h) = size
    let label =
      "drill overflowing " <> int.to_string(w) <> "x" <> int.to_string(h)
    [
      fn() { screen_text.text(m, w, h) |> birdie.snap(label) },
      fn() { screen_text.looks(m, w, h) |> birdie.snap(label <> " looks") },
    ]
  })
  |> all_of
}

pub fn a_pane_scrolls_no_further_than_its_end_test() -> Nil {
  let m = fixture(overflowing)
  let screen = geometry.rect_new(0, 0, 80, 24)
  let output = fn(m: app.Model) {
    let assert Some(s) = m.sitting
    s.scroll.2
  }
  // Scrolled down past the end: it stops where the last line is at the
  // bottom, and stays there.
  let end = output(m)
  assert end > 0
  let again = view.clamp_scroll(app.keypressed(m, "j").0, screen)
  assert output(again) == end
  // One up is one up, at once.
  let back = view.clamp_scroll(app.keypressed(m, "k").0, screen)
  assert output(back) == end - 1
}
