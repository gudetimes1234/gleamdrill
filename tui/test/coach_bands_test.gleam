//// The coach in a concept session follows the help level (plan §6): which
//// turns a fake coach is sent at help 10, 5 and 1, that each turn says the
//// level, and that `+`/`-` move it for the question on screen only.

import concepts_list
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/keymap
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys

const prefix = "ctrl+a"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

fn deliver(m: app.Model) -> app.Model {
  list.fold(runtime.take_posted(), m, fn(m, msg) { app.received(m, msg).0 })
}

fn ran(m: app.Model, passed: Bool) -> app.Model {
  let assert Some(s) = m.sitting
  let run =
    web.Ran(
      web.Cases([
        web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
        web.CaseResult(label: "two", expected: "2", actual: "3", passed:),
      ]),
      "",
    )
  app.received(m, app.RunFinished(s.run_id, run)).0
}

/// A coach that writes down every turn it is told, one per line, and
/// answers each with a hint.
fn telling_coach(dir: String) -> String {
  let script = dir <> "/coach.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":null,\\\"text\\\":\\\"look at mid\\\"}\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  printf '%s\\n' \"$line\" >> '"
        <> dir
        <> "/told'\n  echo '"
        <> reply
        <> "'\ndone\n",
    )
  "sh " <> script
}

/// A binary-search session with the telling coach on and the daemon off,
/// at its first step.
fn session_with_coach(dir: String) -> app.Model {
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", telling_coach(dir))
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  concepts_list.pick(m, "binary-search") |> press(["enter"])
}

/// The question on screen as if the daemon had said its help level.
fn at_help(m: app.Model, help: Int) -> app.Model {
  let assert Some(app.Sitting(concept: Some(session), ..) as s) = m.sitting
  app.Model(
    ..m,
    sitting: Some(
      app.Sitting(
        ..s,
        concept: Some(app.Session(..session, help: Some(help), nudge: 0)),
      ),
    ),
  )
}

fn told(dir: String) -> List(String) {
  case sys.read_file(dir <> "/told") {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
}

/// Whether `act` sent the coach a turn: the turn is out at once; the reply
/// is let in before the next.
fn sends(
  m: app.Model,
  act: fn(app.Model) -> app.Model,
  next: fn(app.Model, Bool) -> Promise(a),
) -> Promise(a) {
  let m = act(m)
  let sent = coach.thinking(m.coach)
  use _ <- promise.await(sleep(300))
  next(deliver(m), sent)
}

/// An idle turn would be due once the code changed and sat still (after a
/// tick of the loop, which puts the question's level on the coach).
fn idle_due(m: app.Model) -> Bool {
  let m = app.update(m, 0).0
  coach.saw(m.coach, m.coach.code <> "\n// more", 0)
  |> coach.due(1_000_000)
  == Some(coach.Idle)
}

/// At `help`: whether a pause, a passing run, a failing run and the ask key
/// each make the coach speak; and the last turn told says the level.
fn turns_at(help: Int) -> Promise(#(List(Bool), String)) {
  let dir = sys.temp_dir("gleamdrill-bands-")
  let m = session_with_coach(dir)
  // The clarify chat comes first: esc skips it.
  assert app.context(m) == keymap.DrillChat
  let m = press(m, ["esc"]) |> at_help(help)
  let idle = idle_due(m)
  use m, passed <- sends(m, ran(_, True))
  use m, failed <- sends(m, ran(_, False))
  use m, asked <- sends(m, press(_, ["c"]))
  let assert Ok(last) = list.last(told(dir))
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
  #([idle, passed, failed, asked], last)
}

pub fn at_help_10_the_coach_speaks_on_everything_test() -> Promise(Nil) {
  use #(spoke, last) <- promise.map(turns_at(10))
  assert spoke == [True, True, True, True]
  assert string.contains(last, "HELP: 10/10. Name the line")
}

pub fn at_help_5_only_failing_runs_and_the_ask_key_test() -> Promise(Nil) {
  use #(spoke, last) <- promise.map(turns_at(5))
  assert spoke == [False, False, True, True]
  assert string.contains(last, "HELP: 5/10. A nudge or a question")
}

pub fn at_help_1_only_the_ask_key_test() -> Promise(Nil) {
  use #(spoke, last) <- promise.map(turns_at(1))
  assert spoke == [False, False, False, True]
  assert string.contains(last, "HELP: 1/10. ")
}

pub fn a_nudge_holds_for_the_question_on_screen_only_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-bands-")
  let m = session_with_coach(dir) |> press(["esc"])
  // The daemon is off: the level is 10 until nudged.
  assert m.coach.help == None || m.coach.help == Some(10)
  let m = press(m, ["-", "-", "-", "-", "-", "-"])
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  assert app.effective_help(session) == 4
  use m, asked <- sends(m, press(_, ["c"]))
  assert asked
  assert m.coach.help == Some(4)
  let assert Ok(last) = list.last(told(dir))
  assert string.contains(last, "HELP: 4/10. A nudge")
  // At 4 a passing run says nothing.
  use m, passed <- sends(m, ran(_, True))
  assert !passed
  // The next question is back at the daemon's level (10 with it off).
  let m = press(m, ["n", "7"])
  let m = case app.context(m) {
    keymap.DrillChat -> press(m, ["esc"])
    _ -> m
  }
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  assert session.nudge == 0
  use m, asked <- sends(m, press(_, ["c"]))
  assert asked
  let assert Ok(last) = list.last(told(dir))
  assert string.contains(last, "HELP: 10/10. ")
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

pub fn the_clarify_chat_follows_the_level_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-bands-")
  let m = session_with_coach(dir)
  assert app.context(m) == keymap.DrillChat
  let ask = ["c", "a", "n", " ", "i", "t", " ", "b", "e", " ", "e", "m", "p"]
  // At 10, the first answer offers the edge cases.
  use m, asked <- sends(at_help(m, 10), press(_, list.append(ask, ["enter"])))
  assert asked
  let assert Ok(last) = list.last(told(dir))
  assert string.contains(last, "HELP: 10/10. In this first answer")
  // At 2, only what is asked.
  use m, asked <- sends(at_help(m, 2), press(_, list.append(ask, ["enter"])))
  assert asked
  let assert Ok(last) = list.last(told(dir))
  assert string.contains(last, "HELP: 2/10. Answer only what is asked")
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}
