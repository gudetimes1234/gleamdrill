//// The live coach through the coach daemon (protocol v1.3), with the fake
//// daemon (`test/fake_coachd.mjs`, `FAKE_COACHD_COACH=1`) running a fake
//// coach: the coach of a concept's step runs in the daemon when it can,
//// and here otherwise (no daemon, an older one, or a coach that crashed
//// there), saying the same turns either way.

import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleamdrill/content/problems/generated/concepts as catalogue
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/coachd
import gleamdrill_tui/keymap
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys

const prefix = "ctrl+a"

const stem = "cbs01_fix_never_ends"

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

/// Lets messages in, a tick of the loop each time, until `done` holds (or
/// about 15 s pass).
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
      use _ <- promise.await(sleep(100))
      wait(app.update(deliver(m), 0).0, done, tries - 1, next)
    }
  }
}

/// A coach that writes down every turn it is told and answers each with a
/// hint.
fn telling_coach(dir: String) -> String {
  let script = dir <> "/coach.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":3,\\\"text\\\":\\\"look at mid\\\"}\"}"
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

type Daemon {
  /// The fake daemon, speaking v1.3 and running coaches.
  Coaching
  /// The fake daemon as it was before v1.3.
  Older
  /// No daemon.
  NoDaemon
}

/// A binary-search session on one step with the telling coach on, the
/// daemon as asked. The daemon runs `daemon_coach` when it runs a coach.
fn session(dir: String, daemon: Daemon, daemon_coach: String) -> app.Model {
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", telling_coach(dir))
  case daemon {
    NoDaemon -> set_env("GLEAMDRILL_COACHD", "0")
    Coaching | Older -> {
      set_env("GLEAMDRILL_COACHD", "1")
      set_env(
        "GLEAMDRILL_COACHD_CMD",
        "node test/fake_coachd.mjs " <> dir <> "/told",
      )
      set_env("FAKE_COACHD_COACH", case daemon {
        Coaching -> "1"
        _ -> ""
      })
    }
  }
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
  // The daemon starts with the session, and takes the coach command it
  // finds then.
  set_env("GLEAMDRILL_COACH_CMD", daemon_coach)
  let assert Ok(c) = catalogue.by_id("binary-search")
  let m = app.start_steps(m, c, [stem])
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  set_env("GLEAMDRILL_COACHD", "0")
  set_env("GLEAMDRILL_COACHD_CMD", "exit 0")
  set_env("FAKE_COACHD_COACH", "")
  m
}

fn lines(file: String) -> List(String) {
  case sys.read_file(file) {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
}

/// What the daemon was told, by op.
fn ops(dir: String, op: String) -> List(String) {
  lines(dir <> "/told")
  |> list.filter(string.contains(_, "\"op\":\"" <> op <> "\""))
}

fn answered(m: app.Model) -> Bool {
  !coach.thinking(m.coach) && m.coach.said != []
}

fn ran(m: app.Model) -> app.Model {
  let assert Some(s) = m.sitting
  let run =
    web.Ran(
      web.Cases([
        web.CaseResult(label: "one", expected: "1", actual: "2", passed: False),
      ]),
      "",
    )
  app.received(m, app.RunFinished(s.run_id, run)).0
}

/// The chat skipped, the question announced; then `c`, and a failing run,
/// each answered. What the coach was told, and the reply the strip shows.
fn ask_and_run(
  m: app.Model,
  dir: String,
  next: fn(app.Model, List(String), coach.Reply) -> Promise(a),
) -> Promise(a) {
  assert app.context(m) == keymap.DrillChat
  let m = press(m, ["esc"])
  use m <- until(m, fn(m) {
    case m.sitting {
      Some(app.Sitting(concept: Some(session), ..)) -> session.announced
      _ -> False
    }
  })
  let m = press(m, ["c"])
  use m <- until(m, answered)
  let m = ran(m)
  use m <- until(m, fn(m) {
    answered(m) && list.length(lines(dir <> "/coach-told")) == 2
  })
  let assert Some(said) = coach.shown(m.coach)
  next(m, lines(dir <> "/coach-told"), said.reply)
}

fn quit(m: app.Model, dir: String) -> Promise(Nil) {
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(300))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

pub fn the_coach_runs_in_coachd_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-coach-coachd-")
  let m = session(dir, Coaching, telling_coach(dir))
  use m, told, reply <- ask_and_run(m, dir)
  assert reply == coach.Reply(coach.Hint, Some(3), "look at mid")
  let assert [asked, after_run] = told
  assert string.contains(asked, "EVENT: the learner asked for a hint")
  assert string.contains(after_run, "EVENT: the learner ran the tests")
  // Through the daemon: one coach opened for the question, with the TUI's
  // prompt, and each turn with its reason.
  let assert [open] = ops(dir, "coach_open")
  assert string.contains(open, "\"concept\":\"binary-search\"")
  assert string.contains(open, "\"stem\":\"" <> stem <> "\"")
  assert string.contains(open, "You are a coach for coding-interview practice")
  let turns = ops(dir, "coach_turn")
  assert list.length(turns) == 2
  assert list.map(turns, fn(t) {
      string.contains(t, "\"reason\":\"asked\"")
      || string.contains(t, "\"reason\":\"run\"")
    })
    == [True, True]
  // The strip told the daemon what it showed, as before.
  assert list.length(
      ops(dir, "append")
      |> list.filter(string.contains(_, "\"type\":\"coach_said\"")),
    )
    == 2
  // Quitting closes it.
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(300))
  let _ = runtime.take_posted()
  assert list.length(ops(dir, "coach_close")) == 1
  sys.remove_dir(dir)
}

pub fn the_same_turns_either_way_test() -> Promise(Nil) {
  let through = sys.temp_dir("gleamdrill-coach-coachd-")
  let here = sys.temp_dir("gleamdrill-coach-coachd-")
  let m = session(through, Coaching, telling_coach(through))
  use m, remote, remote_reply <- ask_and_run(m, through)
  assert list.length(ops(through, "coach_turn")) == 2
  use _ <- promise.await(quit(m, through))
  let m = session(here, NoDaemon, "exit 0")
  use m, local, local_reply <- ask_and_run(m, here)
  assert remote_reply == local_reply
  // The first turn carries the drill's record from earlier sittings, which
  // the first session made; the rest is the same, word for word.
  let assert [first_remote, ..rest_remote] = remote
  let assert [first_local, ..rest_local] = local
  assert rest_remote == rest_local
  let event = fn(turn: String) {
    string.split_once(turn, "EVENT:")
    |> fn(r) {
      case r {
        Ok(#(_, after)) -> after
        Error(Nil) -> ""
      }
    }
  }
  assert event(first_remote) == event(first_local)
  quit(m, here)
}

pub fn an_older_coachd_leaves_the_coach_here_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-coach-coachd-")
  let m = session(dir, Older, telling_coach(dir))
  use m, told, reply <- ask_and_run(m, dir)
  assert reply == coach.Reply(coach.Hint, Some(3), "look at mid")
  assert list.length(told) == 2
  assert ops(dir, "coach_open") == []
  assert ops(dir, "coach_turn") == []
  quit(m, dir)
}

pub fn a_coach_that_crashes_in_coachd_runs_here_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-coach-coachd-")
  // The daemon's coach exits at once; the TUI's own is the telling coach.
  let m = session(dir, Coaching, "exit 3")
  let m = press(m, ["esc"])
  let m = press(m, ["c"])
  use m <- until(m, fn(m) {
    case m.coach.process {
      coach.Failed(_, reason) -> string.contains(reason, "exited with 3")
      _ -> False
    }
  })
  // Asked again: it runs here now, and answers.
  let m = press(m, ["c"])
  use m <- until(m, answered)
  assert lines(dir <> "/coach-told") != []
  let assert Some(said) = coach.shown(m.coach)
  assert said.reply.text == "look at mid"
  assert list.length(ops(dir, "coach_open")) == 1
  quit(m, dir)
}

pub fn the_daemon_dying_takes_its_coach_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-coach-coachd-")
  let m = session(dir, Coaching, telling_coach(dir))
  use m, _, _ <- ask_and_run(m, dir)
  let assert coachd.Ready(daemon) = m.coachd.process
  let assert coach.Running(_) = m.coach.process
  let m = app.received(m, app.CoachdExited(daemon, 1, "boom")).0
  let assert coach.Failed(_, "boom") = m.coach.process
  quit(m, dir)
}
