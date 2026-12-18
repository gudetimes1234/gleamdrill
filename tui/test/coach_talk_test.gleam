//// Talking to the coach: the talk box (`t`, or the prefix and `t` while an
//// editor has the keys), its turn, its prompt, and a whole round trip
//// through a fake coach that answers in the TALK form.

import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/content/problem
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

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "pop")
fn pop(text: String) -> Result(#(String, String), Nil)

fn fresh() -> app.Model {
  app.new(store.empty_guest(), False, prefix)
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

fn type_text(m: app.Model, text: String) -> app.Model {
  case pop(text) {
    Ok(#(first, rest)) -> type_text(press(m, [first]), rest)
    Error(Nil) -> m
  }
}

fn coach_messages() -> List(app.Msg) {
  runtime.take_posted()
  |> list.filter(fn(msg) {
    case msg {
      app.CoachReplied(..) | app.CoachExited(..) -> True
      _ -> False
    }
  })
}

fn deliver(m: app.Model) -> app.Model {
  list.fold(coach_messages(), m, fn(m, msg) { app.received(m, msg).0 })
}

fn sitting(m: app.Model) -> app.Sitting {
  let assert Some(s) = m.sitting
  s
}

const answer = "A Set has O(1) lookups, so yes: one pass is enough."

/// A coach that logs what it is told and answers every turn in the TALK
/// form.
fn fake_talker(dir: String) -> String {
  let script = dir <> "/fake.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"answer\\\",\\\"text\\\":\\\""
    <> answer
    <> "\\\"}\"}"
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

// --- the keys -----------------------------------------------------------------------

pub fn t_talks_in_a_drill_and_after_the_prefix_test() -> Nil {
  let code = keymap.DrillCode(has_check: True, revealed: False)
  assert keymap.resolve(code, prefix, "t") == Ok(keymap.CoachTalk)
  assert keymap.resolve(keymap.DrillStep(False), prefix, "t")
    == Ok(keymap.CoachTalk)
  assert keymap.resolve(keymap.Prefixed, prefix, "t") == Ok(keymap.CoachTalk)
  // The editor in the pane types it; the prefix has it.
  assert keymap.resolve(keymap.DrillTerminal, prefix, "t") == Error(Nil)
  // The box: ↵ sends, esc closes, every other key types.
  assert keymap.resolve(keymap.DrillTalk, prefix, "enter")
    == Ok(keymap.TalkSend)
  assert keymap.resolve(keymap.DrillTalk, prefix, "esc") == Ok(keymap.TalkClose)
  assert keymap.resolve(keymap.DrillTalk, prefix, "t") == Error(Nil)
  // The key bar and the help say so.
  assert list.any(keymap.hints(code, prefix, keymap.Border), fn(row) {
    row.label == "t" && row.hint == "talk"
  })
  assert list.any(
    keymap.hints(keymap.DrillTerminal, prefix, keymap.Footer),
    fn(row) { row.label == "C-a t" && row.hint == "talk" },
  )
}

// --- the turn -----------------------------------------------------------------------

fn problem() -> problem.Problem {
  sitting(fresh() |> app.open_guest("NeetCode 150") |> press(["s", "enter"])).problem
}

fn turn(reason: coach.Reason, help: option.Option(Int)) -> coach.Turn {
  coach.Turn(
    reason:,
    first: False,
    problem: problem(),
    code: "const seen = new Set();",
    previous: "",
    run: Some("1/2 passed"),
    record: "",
    concept: None,
    help:,
    first_question: True,
    repeat: 0,
  )
}

pub fn a_talk_turn_says_what_the_learner_said_test() -> Nil {
  let text = coach.turn_text(turn(coach.Talk("is a Set faster here?"), None))
  assert string.contains(
    text,
    "EVENT: TALK — the learner says: is a Set faster here?",
  )
  assert string.contains(text, "LAST RUN: 1/2 passed")
  assert string.contains(text, "CODE:\n1| const seen = new Set();")
  assert string.ends_with(
    text,
    "in the TALK form: {\"kind\":\"answer\",\"text\":\"...\"}",
  )
  // No HELP line on an ordinary drill.
  assert !string.contains(text, "HELP:")
  // Clipped at 600 characters.
  let long = coach.turn_text(turn(coach.Talk(string.repeat("a", 700)), None))
  assert string.contains(long, string.repeat("a", 600) <> "…")
  assert !string.contains(long, string.repeat("a", 601))
  // In a concept session at help 0-2 it leads with a question back.
  let quiet = coach.turn_text(turn(coach.Talk("why?"), Some(1)))
  assert string.contains(quiet, "HELP: 1/10. Lead with a question back")
  assert coach.reason_name(coach.Talk("x")) == "talk"
}

pub fn the_system_prompt_has_the_talk_rules_test() -> Nil {
  let prompt = coach.system_prompt()
  assert string.contains(prompt, coach.talk_prompt())
  assert string.contains(coach.talk_prompt(), "TALK turns")
  assert string.contains(coach.talk_prompt(), "at most one line of code")
  assert string.contains(coach.talk_prompt(), "lead with a question")
}

pub fn a_talk_turn_is_not_automatic_test() -> Nil {
  let c = coach.Coach(..coach.blank(coach.Running(1)), last_auto: 5)
  // It goes even muted, and leaves the idle timer alone.
  let muted = coach.Coach(..c, muted: True) |> coach.want(coach.Talk("hi"))
  assert coach.due(muted, 10) == Some(coach.Talk("hi"))
  assert coach.sent(muted, coach.Talk("hi"), 10).last_auto == 5
  // A run, a pause or the ask key doesn't push it out while it waits.
  assert coach.want(muted, coach.AfterRun).pending == Some(coach.Talk("hi"))
  assert coach.want(muted, coach.Asked).pending == Some(coach.Talk("hi"))
}

// --- a round trip, with a fake coach ------------------------------------------------

pub fn talking_to_the_coach_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-fake-talker-")
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", fake_talker(dir))
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter"])
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let _ = coach_messages()
  // An ordinary drill: no check before the code.
  assert app.context(m) == keymap.DrillCode(has_check: True, revealed: False)
  let m = press(m, ["tab"])
  let pane = sitting(m).pane
  // `t` opens the box; it has the keys.
  let m = press(m, ["t"])
  assert sitting(m).talking == Some(pane)
  assert app.context(m) == keymap.DrillTalk
  let m = type_text(m, "is a Set faster than a list here?")
  assert sitting(m).talk.input.value == "is a Set faster than a list here?"
  let m = press(m, ["enter"])
  assert app.talk_waiting(m)
  assert sitting(m).talk.said == [#(True, "is a Set faster than a list here?")]
  assert sitting(m).talk.input.value == ""
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert !app.talk_waiting(m)
  assert sitting(m).talk.said
    == [#(True, "is a Set faster than a list here?"), #(False, answer)]
  // The strip's history has it too, for `H`.
  let assert Some(said) = coach.shown(m.coach)
  assert said.reply == coach.Reply(coach.Answer, None, answer)
  // It was told the drill and what was said, as a TALK turn.
  let assert Ok(told) = sys.read_file(dir <> "/told")
  assert string.contains(told, "DRILL: ")
  assert string.contains(
    told,
    "EVENT: TALK — the learner says: is a Set faster than a list here?",
  )
  // The record has both sides.
  let assert Some(id) = m.coach.drill
  let assert Ok(record) = sys.read_file(coach.record_path(id))
  assert string.contains(record, "\"ev\":\"talk\"")
  assert string.contains(record, "\"ev\":\"talk_answer\"")
  // esc closes it, and the focus is back where it was.
  let m = press(m, ["esc"])
  assert sitting(m).talking == None
  assert sitting(m).pane == pane
  assert app.context(m) == keymap.DrillCode(has_check: True, revealed: False)
  // Muted, it still talks. An answer that comes after the box is closed
  // is kept.
  let m = press(m, ["m"])
  assert m.coach.muted
  let m = press(m, ["t"]) |> type_text("and a Map?") |> press(["enter", "esc"])
  assert sitting(m).talking == None
  assert app.talk_waiting(m)
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert !app.talk_waiting(m)
  assert list.length(sitting(m).talk.said) == 4
  // Reopened, it shows what was said.
  let m = press(m, ["t"])
  assert app.context(m) == keymap.DrillTalk
  assert list.last(sitting(m).talk.said) == Ok(#(False, answer))
  // An empty line closes it; a new drill starts the talk over.
  let m = press(m, ["enter"])
  assert sitting(m).talking == None
  let m = press(m, ["n"])
  assert sitting(m).index == 1
  assert sitting(m).talk.said == []
  let m = press(m, ["ctrl+c"])
  assert m.quit
  use _ <- promise.map(sleep(200))
  let _ = coach_messages()
  sys.remove_dir(dir)
}

pub fn the_prefix_then_t_talks_from_the_editor_s_pane_test() -> Nil {
  // The coach on (no turn goes, so nothing need answer).
  set_env("GLEAMDRILL_COACH", "1")
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter"])
  set_env("GLEAMDRILL_COACH", "0")
  // nvim has the keys (a stand-in: no process runs as this id).
  let dir = sys.temp_dir("gleamdrill-fake-term-")
  let m =
    app.Model(
      ..m,
      sitting: option.map(m.sitting, fn(s) {
        app.Sitting(
          ..s,
          pane: app.CodePane,
          term: Some(app.Term(
            id: 987_655,
            dir:,
            file: dir <> "/solution.py",
            name: "nvim",
            live: "",
          )),
        )
      }),
    )
  assert app.context(m) == keymap.DrillTerminal
  let m = press(m, ["ctrl+a", "t"])
  assert app.context(m) == keymap.DrillTalk
  assert sitting(m).talking == Some(app.CodePane)
  // Keys are the box's now, not the editor's.
  let m = type_text(m, "hi")
  assert sitting(m).talk.input.value == "hi"
  // esc gives them back to the editor.
  let m = press(m, ["esc"])
  assert app.context(m) == keymap.DrillTerminal
  assert sitting(m).talk.input.value == "hi"
  let m = press(m, ["ctrl+a", "d"])
  assert m.quit
  assert !sys.exists(dir)
}

pub fn off_the_coach_does_not_talk_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter", "t"])
  assert sitting(m).talking == None
  assert option.map(m.message, string.starts_with(_, "the coach is off"))
    == Some(True)
}
