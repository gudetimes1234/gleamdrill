//// The concept-first screens: the rating screen's 0-10 bar picker, what a
//// rating changed (said once the daemon tells it), and the concepts
//// screen's progress from the daemon's `history` (protocol v1.2), with a
//// fake daemon (`test/fake_coachd.mjs`) and with it off.

import concepts_list
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
import gleamdrill_tui/keymap
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys

const prefix = "ctrl+a"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

fn fresh() -> app.Model {
  app.new(store.empty_guest(), False, prefix)
  |> app.open_guest("NeetCode 150")
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

fn ran(m: app.Model) -> app.Model {
  let assert Some(s) = m.sitting
  let run =
    web.Ran(
      web.Cases([
        web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
      ]),
      "",
    )
  app.received(m, app.RunFinished(s.run_id, run)).0
}

fn session(m: app.Model) -> app.Session {
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  session
}

/// A binary search session's first question, run and ended: the rating is
/// up.
fn rating(m: app.Model) -> app.Model {
  let m = concepts_list.pick(m, "binary-search") |> press(["enter"]) |> ran
  let m = press(m, ["n"])
  assert app.context(m) == keymap.ConceptRate
  m
}

fn deliver(m: app.Model) -> app.Model {
  list.fold(runtime.take_posted(), m, fn(m, msg) { app.received(m, msg).0 })
}

fn state(score: Float, help: Int, questions: Int) -> coachd.State {
  coachd.State(
    score:,
    help:,
    questions:,
    last_e: None,
    sessions: 1,
    in_session: True,
    session_score_start: 0.0,
    recent: [],
  )
}

pub fn the_picker_starts_at_5_and_stays_in_0_to_10_test() -> Nil {
  let m = rating(fresh())
  assert session(m).pick == 5
  let m = press(m, ["h"])
  assert session(m).pick == 4
  let m = press(m, list.repeat("right", 12))
  assert session(m).pick == 10
  let m = press(m, list.repeat("left", 12))
  assert session(m).pick == 0
  // l and right, h and left are the same.
  let m = press(m, ["l", "l", "right", "left", "l"])
  assert session(m).pick == 3
  // Still the rating screen: moving rates nothing.
  assert app.context(m) == keymap.ConceptRate
  assert session(m).played == []
}

pub fn enter_rates_by_the_picker_test() -> Nil {
  let m = rating(fresh()) |> press(["l", "l", "enter"])
  assert app.context(m) != keymap.ConceptRate
  let assert [first] = session(m).played
  assert first.rating == Some(7)
  // The next question's rating screen starts at 5 again.
  let m = ran(m) |> press(["n"])
  assert app.context(m) == keymap.ConceptRate
  assert session(m).pick == 5
}

pub fn digits_and_t_still_rate_at_once_test() -> Nil {
  let m = rating(fresh()) |> press(["l", "3"])
  let assert [first] = session(m).played
  assert first.rating == Some(3)
  let m = ran(m) |> press(["n", "t"])
  let assert [second, _] = session(m).played
  assert second.rating == Some(10)
}

pub fn a_rating_s_change_reads_once_the_daemon_counts_it_test() -> Nil {
  let rated = app.Rated(at: 0, score: 0.42, help: 6, questions: 3)
  assert app.rating_change(rated, state(0.42, 6, 3)) == Error(Nil)
  assert app.rating_change(rated, state(0.51, 5, 4))
    == Ok("score 42% → 51% · help 6 → 5")
  assert app.rating_change(rated, state(0.45, 6, 4))
    == Ok("score 42% → 45% · help 6")
  assert app.rating_change(rated, state(0.421, 6, 4))
    == Ok("score 42% · help 6")
}

pub fn history_lines_read_and_draw_as_a_sparkline_test() -> Nil {
  assert coachd.parse(
      "{\"type\":\"history\",\"req\":\"r1\",\"concept\":\"binary-search\",\"points\":[{\"at\":1765900060000,\"score\":0.44,\"help\":8,\"questions\":1},{\"at\":1765900090000,\"score\":1,\"help\":0,\"questions\":2}]}",
    )
    == coachd.HistoryOf("binary-search", Some("r1"), [
      coachd.Point(at: 1_765_900_060_000, score: 0.44, help: 8, questions: 1),
      coachd.Point(at: 1_765_900_090_000, score: 1.0, help: 0, questions: 2),
    ])
  assert coachd.history_line("r4", "snake")
    == "{\"op\":\"history\",\"req\":\"r4\",\"concept\":\"snake\"}"
  let point = fn(score) { coachd.Point(at: 0, score:, help: 0, questions: 0) }
  // A score of 0 still shows; only the newest that fit are drawn.
  assert coachd.sparkline([point(0.0), point(0.5), point(1.0)], 8) == "▁▅█"
  assert coachd.sparkline([point(0.0), point(0.5), point(1.0)], 2) == "▅█"
  assert coachd.sparkline([], 8) == ""
}

pub fn with_the_daemon_off_there_is_no_history_test() -> Nil {
  let m = fresh() |> press(["c"])
  assert coachd.is_off(m.coachd)
  assert app.concept_history(m, "binary-search") == []
  // An older daemon (no `history` capability) isn't asked.
  let d = coachd.Daemon(..m.coachd, process: coachd.Ready(-1))
  assert coachd.ask_history(d, "binary-search").req == d.req
}

fn with_fake(told: String) -> app.Model {
  set_env("GLEAMDRILL_COACHD", "1")
  set_env("GLEAMDRILL_COACHD_CMD", "node test/fake_coachd.mjs " <> told)
  set_env("FAKE_COACHD_MUTE", "")
  let m = fresh()
  set_env("GLEAMDRILL_COACHD", "0")
  set_env("GLEAMDRILL_COACHD_CMD", "exit 0")
  m
}

/// The concepts screen asks for every concept's history once the daemon
/// is up; a rating's change is said when the daemon counts it; the session's
/// end asks again, so the sparkline has the new point.
pub fn history_comes_with_the_screen_and_after_a_session_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-concept-home-")
  let told = dir <> "/told"
  let _ = runtime.take_posted()
  let m = with_fake(told) |> concepts_list.pick("binary-search")
  use _ <- promise.await(sleep(500))
  let m = deliver(m)
  assert coachd.is_ready(m.coachd)
  use _ <- promise.await(sleep(200))
  let m = deliver(m)
  // Asked, and told: none has a point yet.
  assert coachd.history_of(m.coachd, "binary-search") == Some([])
  assert app.concept_history(m, "snake") == []
  // A session: the first question rated 8 with the picker.
  let m = press(m, ["enter"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m) |> ran |> press(["n", "l", "l", "l", "enter"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  assert m.message == Some("Binary search · score 0% → 40% · help 10 → 6")
  // Ended and saved: the history is asked again, with its point.
  let m = press(m, ["esc", "enter"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  let assert Some(app.Sitting(done: True, ..)) = m.sitting
  let assert [point] = app.concept_history(m, "binary-search")
  assert point.score == 0.4 && point.help == 6 && point.questions == 1
  let m = press(m, ["ctrl+c"])
  assert m.quit
  use _ <- promise.map(sleep(300))
  let told_lines = case sys.read_file(told) {
    Ok(text) -> string.split(text, "\n")
    Error(Nil) -> []
  }
  assert list.count(told_lines, string.starts_with(_, "{\"op\":\"history\""))
    == list.length(concept.all()) + 1
  sys.remove_dir(dir)
}
