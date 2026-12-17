//// Follow-ups in a concept session (plan §4), by key presses with the fake
//// daemon (`test/fake_coachd.mjs`) and the real follow-up harnesses: the
//// silent runs after the base passes, the gates, the offer, taking it (the
//// harness swapped, the title and the coach kept) and declining it.

import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/content/problem
import gleamdrill/content/problems/generated/concepts as catalogue
import gleamdrill/content/problems/generated/followups
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/keymap
import gleamdrill_tui/run
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys
import gleamdrill_tui/view

const prefix = "ctrl+a"

const cbs05 = "cbs05_finish_min_rotated"

const cll01 = "cll01_fix_reverse_list"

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

/// Lets messages in until `done` holds (or about 15 s pass).
fn until(
  m: app.Model,
  done: fn(app.Model) -> Bool,
  next: fn(app.Model) -> Promise(a),
) -> Promise(a) {
  wait(m, done, 100, next)
}

fn wait(
  m: app.Model,
  done: fn(app.Model) -> Bool,
  tries: Int,
  next: fn(app.Model) -> Promise(a),
) -> Promise(a) {
  case done(m) || tries == 0 {
    True -> next(m)
    False -> {
      use _ <- promise.await(sleep(150))
      wait(deliver(m), done, tries - 1, next)
    }
  }
}

fn solution(name: String) -> String {
  let assert Ok(code) =
    sys.read_file("../drills/ts/solutions/" <> name <> ".ts")
  code
}

fn session(m: app.Model) -> app.Session {
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  session
}

fn offer(m: app.Model) -> app.Offer {
  session(m).offer
}

fn with_draft(m: app.Model, code: String) -> app.Model {
  let assert Some(s) = m.sitting
  app.Model(..m, sitting: Some(app.Sitting(..s, draft: code)))
}

/// The draft run on the drill's harness as it is now, for real, and the
/// result received as the app's own run.
fn run_it(m: app.Model, next: fn(app.Model) -> Promise(a)) -> Promise(a) {
  let assert Some(s) = m.sitting
  let assert Some(check) = s.problem.check
  use state <- promise.await(run.run(
    problem.TypeScript,
    None,
    s.draft,
    check.harness,
  ))
  next(app.received(m, app.RunFinished(s.run_id, state)).0)
}

/// A session of `concept` on `steps`, with the fake daemon (at `score`) or
/// with it off, and the coach off.
fn session_of(
  concept: String,
  steps: List(String),
  daemon: Option(#(String, String)),
) -> app.Model {
  let _ = runtime.take_posted()
  case daemon {
    Some(#(told, score)) -> {
      set_env("GLEAMDRILL_COACHD", "1")
      set_env("GLEAMDRILL_COACHD_CMD", "node test/fake_coachd.mjs " <> told)
      set_env("FAKE_COACHD_SCORE", score)
    }
    None -> Nil
  }
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
  set_env("GLEAMDRILL_COACHD", "0")
  set_env("GLEAMDRILL_COACHD_CMD", "exit 0")
  let assert Ok(c) = catalogue.by_id(concept)
  app.start_steps(m, c, steps)
}

type Option(a) =
  option.Option(a)

fn told_lines(told: String) -> List(String) {
  case sys.read_file(told) {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
}

fn kinds(told: String) -> List(String) {
  list.filter_map(told_lines(told), fn(line) {
    case string.split_once(line, "\"type\":\"") {
      Ok(#(_, rest)) ->
        case string.split_once(rest, "\"") {
          Ok(#(kind, _)) -> Ok(kind)
          Error(Nil) -> Error(Nil)
        }
      Error(Nil) -> Error(Nil)
    }
  })
}

fn quit(m: app.Model, dir: String) -> Promise(Nil) {
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  set_env("FAKE_COACHD_SCORE", "")
  set_env("FAKE_COACHD_PICK", "")
  set_env("FAKE_COACHD_ASK", "")
  sys.remove_dir(dir)
}

fn is_offered(m: app.Model) -> Bool {
  case offer(m) {
    app.Offered(..) -> True
    _ -> False
  }
}

// --- the gates, as a rule ------------------------------------------------------------

pub fn the_gates_test() -> Nil {
  let at = fn(runs, hints, offers, session_offers, score) {
    app.gate(
      runs_to_pass: runs,
      asked_hints: hints,
      offers:,
      session_offers:,
      score:,
    )
  }
  assert at(1, 0, 0, 0, 0.7) == app.Open
  // Hard won: none.
  assert at(5, 0, 0, 0, 0.7) == app.Shut
  assert at(4, 2, 0, 0, 0.7) == app.Shut
  // Below .4, only on asking.
  assert at(1, 0, 0, 0, 0.39) == app.OnAsking
  // One a question below .6, two from .6.
  assert at(1, 0, 1, 1, 0.5) == app.Shut
  assert at(1, 0, 1, 1, 0.6) == app.Open
  assert at(1, 0, 2, 1, 0.9) == app.Shut
  // Two a session.
  assert at(1, 0, 0, 2, 0.9) == app.Shut
}

pub fn a_follow_up_needs_the_one_before_it_test() -> Nil {
  let assert [recursive, tail] = followups.for_stem(cll01)
  assert app.eligible(recursive, [])
  assert !app.eligible(tail, [])
  assert !app.eligible(tail, [#("recursive", "declined")])
  assert app.eligible(tail, [#("recursive", "passed")])
  assert app.eligible(tail, [#("recursive", "met_already")])
  assert !app.eligible(recursive, [#("recursive", "met_already")])
}

// --- offered, taken, passed ----------------------------------------------------------

pub fn a_linear_scan_gets_the_faster_follow_up_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  let told = dir <> "/told"
  set_env("FAKE_COACHD_ASK", "Can you find it reading only a few dozen?")
  let m = session_of("binary-search", [cbs05], Some(#(told, "0.7")))
  use m <- until(m, fn(m) { session(m).announced })
  let title = {
    m.sitting |> option.map(fn(s) { s.problem.title })
  }
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  // The base passed: the faster harness runs silently and fails, so the
  // daemon is asked, and its pick is offered with its ask.
  use m <- until(m, is_offered)
  assert offer(m)
    == app.Offered("faster", "Can you find it reading only a few dozen?")
  assert app.context(m) == keymap.FollowUpOffer
  assert session(m).runs == 1
  // ↵ takes it: the harness is the follow-up's, the title and draft stay,
  // and a run goes at once.
  let #(m, effects) = app.keypressed(m, "enter")
  assert effects != []
  let assert Some(s) = m.sitting
  let assert Ok(faster) = list.first(followups.for_stem(cbs05))
  assert option.map(s.problem.check, fn(c) { c.harness })
    == Some(faster.harness)
  assert Some(s.problem.title) == title
  assert s.draft == solution(cbs05 <> "__linear_scan")
  assert session(m).taken == ["Can you find it reading only a few dozen?"]
  // That run shows the new case red.
  use m <- run_it(m)
  let assert Some(app.Sitting(run: web.Ran(web.Cases(cases), _), ..)) =
    m.sitting
  assert list.any(cases, fn(c) {
    !c.passed && string.starts_with(c.label, "follow-up")
  })
  // The reference passes it.
  let m = with_draft(m, solution(cbs05))
  use m <- run_it(m)
  assert session(m).outcomes == [#("faster", "passed")]
  // n: the rating screen lists it; the question is rated as ever.
  let m = press(m, ["n"])
  assert app.context(m) == keymap.ConceptRate
  assert app.follow_up_outcomes(m) == [#("faster", "passed")]
  let m = press(m, ["8"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  let sent = kinds(told)
  assert list.contains(sent, "followup_offered")
  let lines = told_lines(told)
  assert list.any(lines, fn(l) {
    string.contains(l, "\"op\":\"offer_followup\"")
    && string.contains(
      l,
      "\"eligible\":[{\"id\":\"faster\",\"kind\":\"faster\"",
    )
    && string.contains(l, "\"complexity\":")
    && string.contains(l, "\"score\":0.7")
  })
  // Runs during the follow-up say so; the base's runs to pass stay 1.
  assert list.any(lines, fn(l) {
    string.contains(l, "\"type\":\"ran\"")
    && string.contains(l, "\"followup\":\"faster\"")
  })
  assert list.any(lines, fn(l) {
    string.contains(l, "\"type\":\"followup_outcome\"")
    && string.contains(l, "\"outcome\":\"passed\"")
  })
  assert list.any(lines, fn(l) {
    string.contains(l, "\"type\":\"question_finished\"")
    && string.contains(l, "\"runs_to_pass\":1")
    && string.contains(l, "\"runs_total\":3")
  })
  quit(m, dir)
}

pub fn the_reference_meets_it_already_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  let told = dir <> "/told"
  let m = session_of("binary-search", [cbs05], Some(#(told, "0.7")))
  use m <- until(m, fn(m) { session(m).announced })
  let m = with_draft(m, solution(cbs05))
  use m <- run_it(m)
  use m <- until(m, fn(m) { offer(m) == app.Closed })
  assert session(m).outcomes == [#("faster", "met_already")]
  assert app.follow_up_outcomes(m) == [#("faster", "met_already")]
  // Not a run, and never offered.
  assert session(m).runs == 1
  assert session(m).offers == 0
  use _ <- promise.await(sleep(200))
  let lines = told_lines(told)
  assert list.any(lines, fn(l) {
    string.contains(l, "\"outcome\":\"met_already\"")
  })
  assert !list.any(lines, fn(l) { string.contains(l, "offer_followup") })
  quit(m, dir)
}

// --- the gates, in a session ----------------------------------------------------------

pub fn five_runs_to_pass_get_no_offer_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  let m = session_of("binary-search", [cbs05], Some(#(dir <> "/told", "0.7")))
  use m <- until(m, fn(m) { session(m).announced })
  let failed =
    web.Ran(
      web.Cases([
        web.CaseResult(label: "one", expected: "1", actual: "2", passed: False),
      ]),
      "",
    )
  let m =
    list.fold([1, 2, 3, 4], m, fn(m, _) {
      let assert Some(s) = m.sitting
      app.received(m, app.RunFinished(s.run_id, failed)).0
    })
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  assert session(m).runs_to_pass == Some(5)
  use m <- until(m, fn(m) { offer(m) == app.Closed })
  assert session(m).offers == 0
  assert session(m).outcomes == []
  quit(m, dir)
}

pub fn below_04_only_f_and_with_the_daemon_off_the_default_test() -> Promise(
  Nil,
) {
  // The daemon off: the score counts as 0, so the follow-up waits for f.
  let m = session_of("binary-search", [cbs05], None)
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  use m <- until(m, fn(m) { offer(m) == app.Available })
  assert app.follow_up_kept(m)
  assert app.context(m) == keymap.DrillStep(revealed: False)
  assert keymap.resolve(app.context(m), prefix, "f") == Ok(keymap.FollowUpAsk)
  // f: the first eligible, as written.
  let m = press(m, ["f"])
  let assert Ok(faster) = list.first(followups.for_stem(cbs05))
  assert offer(m) == app.Offered("faster", faster.ask)
  assert session(m).session_offers == 1
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(100))
  let _ = runtime.take_posted()
  Nil
}

pub fn declining_goes_on_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  let told = dir <> "/told"
  let m = session_of("binary-search", [cbs05], Some(#(told, "0.7")))
  use m <- until(m, fn(m) { session(m).announced })
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  use m <- until(m, is_offered)
  // n declines it; with none left the question ends, to its rating.
  let m = press(m, ["n"])
  assert session(m).outcomes == [#("faster", "declined")]
  assert app.context(m) == keymap.ConceptRate
  use _ <- promise.await(sleep(300))
  assert list.any(told_lines(told), fn(l) {
    string.contains(l, "\"outcome\":\"declined\"")
  })
  quit(m, dir)
}

pub fn a_null_pick_offers_nothing_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  set_env("FAKE_COACHD_PICK", "null")
  let m = session_of("binary-search", [cbs05], Some(#(dir <> "/told", "0.7")))
  use m <- until(m, fn(m) { session(m).announced })
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  use m <- until(m, fn(m) { offer(m) == app.Closed })
  assert session(m).offers == 0
  assert m.message == None
    || !string.contains(option.unwrap(m.message, ""), "follow")
  quit(m, dir)
}

pub fn the_tail_one_comes_after_the_recursive_one_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  let told = dir <> "/told"
  let m = session_of("linked-list-pointers", [cll01], Some(#(told, "0.7")))
  use m <- until(m, fn(m) { session(m).announced })
  // The loop: recursive first (tail needs it).
  let m = with_draft(m, solution(cll01))
  use m <- run_it(m)
  use m <- until(m, is_offered)
  let assert app.Offered("recursive", _) = offer(m)
  let #(m, _) = app.keypressed(m, "enter")
  let m = with_draft(m, solution(cll01 <> "__recursion"))
  use m <- run_it(m)
  assert list.key_find(session(m).outcomes, "recursive") == Ok("passed")
  // Passed: now the tail one is eligible, runs silently, fails, is offered.
  use m <- until(m, is_offered)
  let assert app.Offered("tail", _) = offer(m)
  assert session(m).offers == 2
  quit(m, dir)
}

// --- the coach goes on --------------------------------------------------------------

/// A coach that writes down every turn and answers with a hint.
fn telling_coach(dir: String) -> String {
  let script = dir <> "/coach.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":null,\\\"text\\\":\\\"read less\\\"}\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  printf '%s\\n' \"$line\" >> '"
        <> dir
        <> "/coach-told'\n  echo '"
        <> reply
        <> "'\ndone\n",
    )
  "sh " <> script
}

pub fn the_coach_is_told_and_not_restarted_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", telling_coach(dir))
  let m = session_of("binary-search", [cbs05], Some(#(dir <> "/told", "0.7")))
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  // The chat first: skipped.
  assert app.context(m) == keymap.DrillChat
  let m = press(m, ["esc"])
  use m <- until(m, fn(m) { session(m).announced })
  // Asked once, so the coach's process is up.
  let m = press(m, ["c"])
  use m <- until(m, fn(m) { !coach.thinking(m.coach) })
  let assert coach.Running(before) = m.coach.process
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  use m <- until(m, is_offered)
  let #(m, _) = app.keypressed(m, "enter")
  let m = app.update(m, 0).0
  use m <- until(m, fn(m) { !coach.thinking(m.coach) })
  let assert coach.Running(after) = m.coach.process
  assert after == before
  let assert Ok(text) = sys.read_file(dir <> "/coach-told")
  assert string.contains(text, "EVENT: FOLLOW-UP")
  assert string.contains(text, "follow-up: ")
  quit(m, dir)
}

// --- other drills ---------------------------------------------------------------------

pub fn an_ordinary_drill_has_none_test() -> Promise(Nil) {
  let _ = runtime.take_posted()
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
    |> press(["s", "enter"])
  let assert Some(s) = m.sitting
  assert s.concept == None
  let passed =
    web.Ran(
      web.Cases([
        web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
      ]),
      "",
    )
  let m = app.received(m, app.RunFinished(s.run_id, passed)).0
  use _ <- promise.map(sleep(300))
  let posted = runtime.take_posted()
  assert !list.any(posted, fn(msg) {
    case msg {
      app.FollowUpProbed(..) -> True
      _ -> False
    }
  })
  let assert Some(after) = m.sitting
  assert after.problem == s.problem
  let _ = press(m, ["ctrl+c"])
  Nil
}

fn coach_turns(dir: String) -> List(String) {
  told_lines(dir <> "/coach-told")
}

pub fn taking_a_follow_up_is_one_coach_turn_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-followups-")
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", telling_coach(dir))
  // Score 0: help 10, where every run gets a turn; the follow-up waits for f.
  let m = session_of("binary-search", [cbs05], Some(#(dir <> "/told", "0")))
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let m = press(m, ["esc"])
  use m <- until(m, fn(m) { session(m).announced })
  assert app.effective_help(session(m)) == 10
  let m = with_draft(m, solution(cbs05 <> "__linear_scan"))
  use m <- run_it(m)
  // The base's run: its turn.
  use m <- until(m, fn(m) {
    offer(m) == app.Available && !coach.thinking(m.coach)
  })
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  let before = list.length(coach_turns(dir))
  assert before == 1
  let m = press(m, ["f"])
  use m <- until(m, is_offered)
  // Taken: the follow-up's turn, and none for the run taking it started.
  let #(m, _) = app.keypressed(m, "enter")
  // Its turn goes out; the run comes back while it is in flight.
  let m = app.update(m, 0).0
  assert coach.thinking(m.coach)
  use m <- run_it(m)
  use m <- until(m, fn(m) { !coach.thinking(m.coach) })
  use _ <- promise.await(sleep(400))
  let m = app.update(deliver(m), 0).0
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  let turns = coach_turns(dir)
  assert list.length(turns) == 2
  let assert Ok(last) = list.last(turns)
  assert string.contains(last, "EVENT: FOLLOW-UP")
  // The learner's next run is answered as ever.
  let m = press(m, ["r"])
  use m <- run_it(m)
  use m <- until(m, fn(m) { !coach.thinking(m.coach) })
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  let turns = coach_turns(dir)
  assert list.length(turns) == 3
  let assert Ok(last) = list.last(turns)
  assert string.contains(last, "the learner ran the tests")
  quit(m, dir)
}

pub fn failing_cases_come_first_test() -> Nil {
  let case_ = fn(label, passed) {
    web.CaseResult(label:, expected: "1", actual: "1", passed:)
  }
  assert view.failing_first([
      case_("a", True),
      case_("b", False),
      case_("c", True),
      case_("follow-up: d", False),
    ])
    |> list.map(fn(c) { c.label })
    == ["b", "follow-up: d", "a", "c"]
}
