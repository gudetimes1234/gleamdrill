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
import fsrs
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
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

/// The daemon's word on a few concepts, as a fake would say it (put in the
/// model by hand): scores, help levels, the last questions and each one's
/// progress, the newest point two days old. One concept has a card, due
/// in two hours. The daemon counts as up, so no "off" line shows.
fn scored() -> app.Model {
  let m = studying()
  let day = 86_400_000
  let then = sys.now_ms() - 2 * day - 3_600_000
  let state = fn(score, help, questions, recent) {
    coachd.State(
      score:,
      help:,
      questions:,
      last_e: None,
      sessions: 2,
      in_session: False,
      session_score_start: 0.0,
      recent:,
    )
  }
  let recent = fn(stem, rating, runs_to_pass, asked_hints) {
    coachd.Recent(
      stem:,
      rating: Some(rating),
      e: None,
      runs_to_pass:,
      asked_hints:,
      skipped: False,
    )
  }
  let points = fn(scores: List(Float)) {
    let n = list.length(scores)
    list.index_map(scores, fn(score, i) {
      coachd.Point(
        at: then - { n - 1 - i } * day,
        score:,
        help: 10 - i,
        questions: i + 1,
      )
    })
  }
  let d =
    m.coachd
    |> coachd.heard(
      "dictionary-encoding",
      state(0.62, 4, 6, [
        recent("amp39_map_number", 8, Some(1), 0),
        recent("amp38_split_first_colon", 5, Some(3), 2),
        recent("amp37_first_seen_map", 3, None, 1),
      ]),
    )
    |> coachd.heard_history(
      "dictionary-encoding",
      points([0.1, 0.25, 0.4, 0.38, 0.55, 0.62]),
    )
    |> coachd.heard("counting-events", state(0.35, 7, 2, []))
    |> coachd.heard_history("counting-events", points([0.2, 0.35]))
    |> coachd.heard("snake", state(0.05, 10, 1, []))
    |> coachd.heard_history("snake", points([0.05]))
    |> coachd.heard("binary-search", state(0.9, 1, 4, []))
    |> coachd.heard_history("binary-search", points([0.5, 0.7, 0.8, 0.9]))
  let #(concepts, _) =
    concept.review(
      m.guest.concepts,
      "dictionary-encoding",
      fsrs.Good,
      timestamp.system_time(),
    )
  app.Model(
    ..m,
    coachd: coachd.Daemon(..d, process: coachd.Ready(0)),
    guest: store.Guest(..m.guest, concepts:),
  )
  |> press(["c"])
}

/// The concepts screen with the daemon's scores and progress.
pub fn concepts_scored_test() -> Nil {
  let m = fixture(scored)
  snap_all("concepts scored", m)
  snap_depths("concepts scored", m)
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

/// The talk box open on a drill, a question asked and answered (put in the
/// model by hand) and the next one being typed: where the output and the
/// coach's strip were, the code pane beside or above it.
pub fn talk_box_test() -> Nil {
  fixture(fn() {
    let m = studying() |> press(["enter"])
    let said = [
      #(True, "is a Set faster than a list for the lookups here?"),
      #(
        False,
        "Yes: a Set's has() is O(1) where includes() walks the list. What do you need to remember about each number as you pass it?",
      ),
    ]
    let m =
      app.Model(
        ..m,
        coach: coach.Coach(..m.coach, process: coach.Running(424_242)),
        sitting: option.map(m.sitting, fn(s) {
          app.Sitting(
            ..s,
            talking: Some(s.pane),
            talk: app.Chat(..app.new_chat(app.Talking), said:),
          )
        }),
      )
    m
  })
  |> fn(m) {
    list.flat_map([#(40, 20), #(80, 24), #(120, 40)], fn(size) {
      let #(w, h) = size
      let label = "talk " <> int.to_string(w) <> "x" <> int.to_string(h)
      [
        fn() { screen_text.text(m, w, h) |> birdie.snap(label) },
        fn() { screen_text.looks(m, w, h) |> birdie.snap(label <> " looks") },
      ]
    })
    |> all_of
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

/// The rating screen with the daemon's score known, the picker moved to 7.
pub fn concept_rating_picked_test() -> Nil {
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
    let m = app.received(m, app.RunFinished(s.run_id, passed)).0
    let state =
      coachd.State(
        score: 0.42,
        help: 6,
        questions: 3,
        last_e: None,
        sessions: 1,
        in_session: True,
        session_score_start: 0.4,
        recent: [],
      )
    app.Model(..m, coachd: coachd.heard(m.coachd, "binary-search", state))
    |> press(["n", "l", "l"])
  })
  |> snap_all("rating picked", _)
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

/// The Amplitude "Map · word to index" drill, written with `for...in` (the
/// mistake the coach kept naming), after a failing run, with the coach's
/// reply (put in the model by hand) and the strip lit or not.
fn for_in_drill(lit: Bool) -> app.Model {
  let m =
    app.open_guest(
      app.new(store.empty_guest(), False, prefix),
      "Amplitude Tech Screen",
    )
  let title = "Map · word to index, first seen first"
  let assert Ok(#(_, at)) =
    app.browse_refs(m)
    |> list.index_map(fn(ref, i) { #(ref, i) })
    |> list.find(fn(pair) { { pair.0 }.title == title })
  let m =
    app.Model(
      ..m,
      clock: 0,
      shared: web.Model(..m.shared, now: timestamp.from_unix_seconds(clock)),
      screen: screen.Browse,
      browse: app.Browse(cursor: at, filter: "", typing: False),
    )
    |> press(["enter"])
  let assert Some(s) = m.sitting
  let code =
    "// A Map from each distinct word to its index, in first-appearance order.
export function indexWords(words) {
  const index = new Map();
  for (const word in words) if (!index.has(word)) index.set(word, index.size);
  return index;
}
"
  let m = app.Model(..m, sitting: Some(app.Sitting(..s, draft: code)))
  let run =
    web.Ran(
      web.Cases([
        web.CaseResult(
          label: "three words",
          expected: "Map(3) {\"USA\" => 0, \"Mexico\" => 1, \"Canada\" => 2}",
          actual: "Map(3) {\"0\" => 0, \"1\" => 1, \"2\" => 2}",
          passed: False,
        ),
        web.CaseResult(
          label: "empty",
          expected: "Map(0) {}",
          actual: "Map(0) {}",
          passed: True,
        ),
      ]),
      "",
    )
  let m = app.received(m, app.RunFinished(s.run_id, run)).0
  let said =
    coach.Said(
      coach.Reply(
        coach.Mistake,
        Some(4),
        "for...in walks the array's indexes, not its words: use for...of.",
      ),
      False,
      0,
    )
  app.Model(
    ..m,
    coach: coach.Coach(
      ..m.coach,
      process: coach.Running(424_242),
      said: [said],
      flash_at: case lit {
        True -> Some(0)
        False -> None
      },
    ),
  )
}

/// After a failing run the coach's reply is at the top of the output pane,
/// above the failing cases, labelled `◆ coach` (and still in the strip).
pub fn coach_on_top_test() -> Nil {
  let m = fixture(fn() { for_in_drill(False) })
  list.flat_map([#(40, 20), #(80, 24), #(120, 40), #(200, 60)], fn(size) {
    let #(w, h) = size
    let label = "coach on top " <> int.to_string(w) <> "x" <> int.to_string(h)
    [
      fn() { screen_text.text(m, w, h) |> birdie.snap(label) },
      fn() { screen_text.looks(m, w, h) |> birdie.snap(label <> " looks") },
    ]
  })
  |> all_of
}

/// An idle-time hint just came: the strip's top edge is lit, and says so.
pub fn coach_strip_lit_test() -> Nil {
  let m = fixture(fn() { for_in_drill(True) })
  all_of([
    fn() { screen_text.text(m, 80, 24) |> birdie.snap("coach lit 80x24") },
    fn() {
      screen_text.looks(m, 80, 24) |> birdie.snap("coach lit 80x24 looks")
    },
  ])
}
