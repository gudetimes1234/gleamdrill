//// The coach's strip fits the whole reply: it grows into the code pane (the
//// output pane keeps its size) up to the larger of 6 rows and a third of
//// the pane, and a longer reply is paged with `h` ("… h more").

import etui/geometry
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys

const prefix = "ctrl+a"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

/// The user's reply, as it was cut, made whole and about 300 characters.
const reply =
  "Returning mid on the first match returns a copy, not the first one. Ask whether the equal case should shrink right to mid, as the search does for values above the target, so the loop keeps looking left until left meets right and the first copy is the one left standing."

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

/// A drill with the coach watching and `text` on screen about line 18.
fn saying(text: String) -> #(app.Model, app.Sitting) {
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
    |> press(["s", "enter"])
  let said = coach.Said(coach.Reply(coach.Hint, Some(18), text), False, 0)
  let m =
    app.Model(
      ..m,
      coach: coach.Coach(..m.coach, process: coach.Running(424_242), said: [
        said,
      ]),
    )
  let assert Some(s) = m.sitting
  #(m, s)
}

fn code_pane(layout: app.DrillLayout) -> geometry.Rect {
  let assert Ok(rect) = list.key_find(layout.panes, app.CodePane)
  rect
}

fn output_pane(layout: app.DrillLayout) -> Result(geometry.Rect, Nil) {
  list.key_find(layout.panes, app.OutputPane)
}

/// The words of the pages, markers taken out.
fn words(pages: List(List(String)), marker: String) -> String {
  list.flatten(pages)
  |> list.map(fn(row) { string.replace(row, " " <> marker, "") })
  |> string.join(" ")
}

pub fn a_long_reply_shows_in_full_at_80_and_140_test() -> Nil {
  let #(m, s) = saying(reply <> " " <> reply)
  assert string.length(reply <> " " <> reply) > 400
  let #(short, _) = saying("Store next first.")
  list.each([#(80, 40), #(140, 40)], fn(size) {
    let area = geometry.rect_new(0, 0, size.0, size.1)
    let long = app.layout(m, s, area)
    let little = app.layout(short, s, area)
    let assert Some(strip) = long.coach
    let assert Some(small) = little.coach
    // Under the cap, every word shows, on one page with no "more".
    let cap =
      int_max(6, { code_pane(long).size.height + strip.size.height } / 3)
    assert strip.size.height <= cap
    let pages = app.strip_pages(m, s, strip)
    let assert [page] = pages
    assert string.join(page, " ") == "line 18 · " <> reply <> " " <> reply
    assert strip.size.height == 1 + list.length(page)
    // A short one keeps the strip at its three rows.
    assert small.size.height == app.coach_rows
    // The code pane gives the rows; the output pane keeps its size.
    assert code_pane(little).size.height - code_pane(long).size.height
      == strip.size.height - small.size.height
    assert output_pane(long) == output_pane(little)
  })
}

pub fn the_user_s_reply_fits_at_140_by_40_test() -> Nil {
  let #(m, s) = saying(reply)
  let layout = app.layout(m, s, geometry.rect_new(0, 0, 140, 39))
  let assert Some(strip) = layout.coach
  let assert [page] = app.strip_pages(m, s, strip)
  assert string.join(page, " ") == "line 18 · " <> reply
  assert strip.size.height == 1 + list.length(page)
  assert !string.contains(string.join(page, " "), "more")
}

fn int_max(a: Int, b: Int) -> Int {
  case a > b {
    True -> a
    False -> b
  }
}

/// A coach that answers every turn with `text`.
fn long_coach(dir: String, text: String) -> String {
  let script = dir <> "/coach.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":18,\\\"text\\\":\\\""
    <> text
    <> "\\\"}\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  echo '" <> reply <> "'\ndone\n",
    )
  "sh " <> script
}

pub fn an_over_cap_reply_is_paged_with_h_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-strip-")
  let text = string.join(list.repeat(reply, 4), " ")
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", long_coach(dir, text))
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
    |> press(["s", "enter"])
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let m = press(m, ["c"])
  use _ <- promise.await(sleep(400))
  let m =
    list.fold(runtime.take_posted(), m, fn(m, msg) { app.received(m, msg).0 })
  let assert Some(said) = coach.shown(m.coach)
  assert said.reply.text == text
  let assert Some(s) = m.sitting
  // `h` reads the screen's size: 80 by 24 in the tests, less the tab bar
  // and the key bar.
  let assert Some(strip) =
    app.layout(m, s, app.body(geometry.rect_new(0, 0, 80, 24))).coach
  let pages = app.strip_pages(m, s, strip)
  let count = list.length(pages)
  assert count > 1
  let marker = "… h more"
  // Every page but the last ends "… h more"; together they are the reply.
  let assert Ok(last) = list.last(pages)
  assert list.all(list.take(pages, count - 1), fn(page) {
    let assert Ok(row) = list.last(page)
    string.ends_with(row, marker)
  })
  assert !list.any(last, string.contains(_, marker))
  assert words(pages, marker) == "line 18 · " <> text
  // h pages through to the last, then round to the first.
  assert app.strip_page(m, s, strip) == result_first(pages)
  let at_end = press(m, list.repeat("h", count - 1))
  assert app.strip_page(at_end, s, strip) == last
  let round = press(at_end, ["h"])
  assert app.strip_page(round, s, strip) == result_first(pages)
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

fn result_first(pages: List(List(String))) -> List(String) {
  case pages {
    [first, ..] -> first
    [] -> []
  }
}

pub fn a_short_reply_says_h_has_nothing_more_test() -> Nil {
  let #(m, _) = saying("Store next first.")
  let m = press(m, ["h"])
  assert option.map(m.message, string.starts_with(_, "the whole reply"))
    == Some(True)
  assert m.coach.page == 0
}

pub fn pages_split_by_rows_and_keep_every_word_test() -> Nil {
  let text = "one two three four five six seven eight nine ten"
  assert coach.pages(text, 20, 5, "… h more")
    == [
      ["one two three four", "five six seven eight", "nine ten"],
    ]
  let pages = coach.pages(text, 12, 2, "… h")
  assert list.all(pages, fn(page) {
    list.all(page, fn(row) { string.length(row) <= 12 })
  })
  assert words(pages, "… h") == text
}
