//// Concept sessions and the check for understanding: the step picker over
//// several record histories, the concept cards in the guest file (an old
//// file without them too), a whole session by key presses, and the chat
//// before the code through a fake coach.

import concepts_list
import fsrs
import gleam/javascript/promise.{type Promise}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import gleamdrill/content/problems/generated/concepts as catalogue
import gleamdrill/domain/guest
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
import gleamdrill_tui/keymap
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys
import wire

const prefix = "ctrl+a"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "pop")
fn pop(text: String) -> Result(#(String, String), Nil)

// --- the step picker ----------------------------------------------------------------

const steps = ["s1", "s2", "s3", "s4", "s5", "s6"]

fn step(session: Int, name: String, passed: Bool, clean: Bool) {
  concept.StepEvent(session:, step: name, passed:, clean:)
}

pub fn a_new_concept_serves_its_first_four_steps_test() -> Nil {
  assert concept.pick(steps, []) == ["s1", "s2", "s3", "s4"]
  // A short concept serves what it has, up to three.
  assert concept.pick(["a", "b"], []) == ["a", "b"]
}

pub fn failed_steps_come_back_first_test() -> Nil {
  let history = [
    step(1, "s1", True, True),
    step(1, "s2", False, False),
    step(1, "s3", True, False),
  ]
  // s2 failed: first in. Then the unseen s4, s5, s6 (four weak or unseen:
  // four steps). s1 passed cleanly last time: out. s3 passed with help.
  assert concept.pick(steps, history) == ["s2", "s4", "s5", "s6"]
}

pub fn clean_passes_rest_unless_nothing_else_test() -> Nil {
  // Everything seen; the last session passed s4, s5, s6 cleanly.
  let history = [
    step(1, "s1", True, False),
    step(1, "s2", True, False),
    step(1, "s3", True, True),
    step(2, "s4", True, True),
    step(2, "s5", True, True),
    step(2, "s6", True, True),
  ]
  // Help before beats clean before: s1, s2, then s3 (clean, but not last
  // session). Three, in the concept's order.
  assert concept.pick(steps, history) == ["s1", "s2", "s3"]
  // A concept whose every step went cleanly last time serves them anyway.
  let all_clean = list.map(steps, fn(name) { step(5, name, True, True) })
  assert concept.pick(steps, all_clean) == ["s1", "s2", "s3"]
}

pub fn the_last_try_counts_and_fewer_tries_go_first_test() -> Nil {
  let history = [
    // s1 failed once, then passed with help: not failing any more.
    step(1, "s1", False, False),
    step(2, "s1", True, False),
    // s2 and s3 passed with help, s3 twice.
    step(1, "s3", True, False),
    step(2, "s3", True, False),
    step(2, "s2", True, False),
    // s4 failed in the last session.
    step(2, "s4", False, False),
  ]
  // s4 (failing), then unseen s5 and s6, then the least tried with help:
  // s2 (once) before s1 and s3 (twice). Weak or unseen: three, so three.
  assert concept.pick(steps, history) == ["s4", "s5", "s6"]
  let fewer = list.filter(history, fn(e) { e.step != "s4" })
  // Unseen s4, then s2 (tried once), then s1 and s3 (twice each): the
  // concept's order breaks that tie.
  assert concept.pick(["s1", "s2", "s3", "s4"], fewer) == ["s1", "s2", "s4"]
}

pub fn the_record_reads_as_history_test() -> Nil {
  let lines = [
    "{\"t\":1,\"ev\":\"step\",\"session\":7,\"step\":\"s1\",\"passed\":true,\"hints\":0,\"peeked\":false}",
    "{\"t\":2,\"ev\":\"step\",\"session\":7,\"step\":\"s2\",\"passed\":true,\"hints\":2}",
    "{\"t\":3,\"ev\":\"session\",\"session\":7,\"rating\":\"hard\"}",
    "not json",
  ]
  assert concept.history(lines)
    == [step(7, "s1", True, True), step(7, "s2", True, False)]
  let summary = concept.summarize(lines)
  assert string.contains(summary, "1 sessions rated (latest first: hard)")
  assert string.contains(summary, "2 steps played, 2 passed, 2 hints")
  assert concept.summarize([]) == ""
}

// --- the cards ----------------------------------------------------------------------

pub fn due_times_read_as_a_learner_says_them_test() -> Nil {
  assert concept.due_text(0) == "now"
  assert concept.due_text(1800) == "in 30m"
  assert concept.due_text(7200) == "in 2h"
  assert concept.due_text(4500) == "in 1h 15m"
  assert concept.due_text(86_400) == "tomorrow"
  assert concept.due_text(2 * 86_400) == "in 2d"
}

pub fn a_concept_card_is_scheduled_on_the_concept_steps_test() -> Nil {
  let now = timestamp.from_unix_seconds(1_767_268_800)
  let store = concept.empty()
  let #(store, card) = concept.review(store, "binary-search", fsrs.Again, now)
  assert fsrs.interval_seconds(card.card, now) == 1800
  let #(_, card) = concept.review(store, "binary-search", fsrs.Good, now)
  assert card.reviews == 2
  assert card.last_rating == Some(fsrs.Good)
  assert concept.preview(concept.empty(), "x", fsrs.Good, now) == 7200
  assert concept.preview(concept.empty(), "x", fsrs.Easy, now) == 2 * 86_400
}

pub fn concept_cards_ride_in_the_guest_file_test() -> Nil {
  let now = timestamp.from_unix_seconds(1_767_268_800)
  let #(concepts, card) =
    concept.review(concept.empty(), "binary-search", fsrs.Good, now)
  let settings = concept.Settings(..concept.default_settings(), maximum_days: 3)
  let saved =
    store.Guest(
      ..store.empty_guest(),
      concepts: concept.Store(..concepts, settings:),
    )
  let text = store.encode_guest(saved, now)
  // Still an export the web reads: the archive's keys, and ours.
  assert string.starts_with(text, "{\"gleamdrill\":")
  let assert Ok(loaded) = store.decode_guest(text)
  assert loaded.concepts.settings == settings
  let assert [back] = loaded.concepts.cards
  assert back.id == "binary-search"
  assert back.card.state == card.card.state
  assert back.card.memory == card.card.memory
  assert fsrs.to_epoch(back.card.due) == fsrs.to_epoch(card.card.due)
  assert back.last_rating == Some(fsrs.Good)
  assert back.reviews == 1
}

pub fn an_old_guest_file_still_loads_test() -> Nil {
  let now = timestamp.from_unix_seconds(1_767_268_800)
  // As written before concepts: the bare archive.
  let old =
    guest.archive(guest.empty(), wire.default_account(), [], now)
    |> wire.archive_to_json
    |> json.to_string
  let assert Ok(loaded) = store.decode_guest(old)
  assert loaded.concepts == concept.empty()
  // A concepts block with only some settings takes the defaults for the rest.
  let partial =
    string.drop_end(old, 1)
    <> ",\"concepts\":{\"settings\":{\"learningSteps\":[20]}}}"
  let assert Ok(loaded) = store.decode_guest(partial)
  assert loaded.concepts.settings.learning_steps == [20]
  assert loaded.concepts.settings.relearning_steps == [30]
  assert loaded.concepts.settings.maximum_days == 2
  // A block that doesn't read refuses the file, as a bad archive does.
  let broken = string.drop_end(old, 1) <> ",\"concepts\":{\"cards\":[1]}}"
  assert store.decode_guest(broken) == Error(Nil)
}

// --- a session, by key presses ------------------------------------------------------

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

pub fn a_concept_session_from_start_to_rating_test() -> Nil {
  // The tests run with the coach and its daemon off: no chat before the
  // code, and the events go to pending.jsonl.
  let m =
    app.open_guest(fresh(), "NeetCode 150")
    |> concepts_list.pick("binary-search")
  assert app.context(m) == keymap.ConceptList
  let m = press(m, ["enter"])
  assert m.concepts == None
  let assert Some(s) = m.sitting
  let assert Some(session) = s.concept
  assert session.id == "binary-search"
  let count = list.length(s.refs)
  assert count >= 3 && count <= 4
  assert list.length(session.steps) == count
  assert s.chat == None
  assert app.context(m) == keymap.DrillStep(revealed: False)
  // A step starts from its starter, and has no grades.
  let assert Some(check) = s.problem.check
  assert s.draft == check.starter
  assert keymap.resolve(app.context(m), prefix, "3") == Error(Nil)
  // A passing run on the first: n ends the question and asks for a rating.
  let m =
    app.received(m, app.RunFinished(s.run_id, passing_run())).0
    |> press(["n"])
  assert app.context(m) == keymap.ConceptRate
  // Rated 7: on to the next step.
  let m = press(m, ["7"])
  assert app.context(m) == keymap.DrillStep(revealed: False)
  // The rest have no run: n skips each, with no rating.
  let m = press(m, list.repeat("n", count - 1))
  let assert Some(s) = m.sitting
  assert s.done
  assert app.context(m) == keymap.DrillDone
  let assert Some(session) = s.concept
  assert list.length(session.played) == count
  let assert Ok(first) = list.last(session.played)
  assert first.passed && first.runs == 1 && first.rating == Some(7)
  let assert [last, ..] = session.played
  assert last.rating == None
  // The card is reviewed by the mean rating / 10 (the daemon is off): .7
  // is good, back in 2 hours.
  let assert Some(ended) = session.ended
  assert ended.rating == fsrs.Good
  assert !ended.evidence
  assert ended.score == None
  assert concept.due_text(ended.seconds) == "in 2h"
  let assert Some(card) = concept.card_for(m.guest.concepts, "binary-search")
  assert card.last_rating == Some(fsrs.Good)
  // The record has each step and the session, keyed by the concept.
  let record = concept.read_record("binary-search")
  assert list.length(concept.history(record)) >= count
  assert list.any(record, fn(line) {
    string.contains(line, "\"ev\":\"session\"")
    && string.contains(line, "\"rating\":\"good\"")
    && string.contains(line, "\"concept\":\"binary-search\"")
  })
  // Back to study.
  let m = press(m, ["enter"])
  assert m.sitting == None
}

fn passing_run() -> web.RunState {
  web.Ran(
    web.Cases([
      web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
    ]),
    "",
  )
}

// --- the check for understanding, with a fake coach ---------------------------------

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

/// A coach that logs what it is told and answers each turn as the
/// interviewer would.
fn fake_interviewer(dir: String) -> String {
  let script = dir <> "/fake.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"answer\\\",\\\"text\\\":\\\"Yes: one case passes an empty list.\\\"}\"}"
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

fn chat_of(m: app.Model) -> app.Chat {
  let assert Some(app.Sitting(chat: Some(chat), ..)) = m.sitting
  chat
}

pub fn the_chat_before_the_code_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-fake-interviewer-")
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", fake_interviewer(dir))
  let m = app.open_guest(fresh(), "NeetCode 150")
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let _ = coach_messages()
  let m = concepts_list.pick(m, "linked-list-pointers") |> press(["enter"])
  let assert Some(s) = m.sitting
  let assert Some(session) = s.concept
  assert session.id == "linked-list-pointers"
  assert app.context(m) == keymap.DrillChat
  // Keys type into the line, even the drill's own.
  let m = type_text(m, "can the list be empty?")
  assert chat_of(m).input.value == "can the list be empty?"
  let m = press(m, ["enter"])
  assert app.chat_waiting(m)
  assert chat_of(m).said == [#(True, "can the list be empty?")]
  assert chat_of(m).input.value == ""
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert !app.chat_waiting(m)
  assert chat_of(m).said
    == [
      #(True, "can the list be empty?"),
      #(False, "Yes: one case passes an empty list."),
    ]
  // It was told the concept, the drill, and the question as a CLARIFY turn.
  let assert Ok(told) = sys.read_file(dir <> "/told")
  assert string.contains(told, "CONCEPT SESSION: Linked list pointers")
  assert string.contains(told, "EVENT: CLARIFY")
  assert string.contains(told, "can the list be empty?")
  // An empty line ends it: the code pane opens.
  let m = press(m, ["enter"])
  let assert Some(s) = m.sitting
  assert s.chat == None
  assert s.pane == app.CodePane
  assert app.context(m) == keymap.DrillStep(revealed: False)
  // The drill's record has the question and the answer, with the concept.
  let assert Some(id) = m.coach.drill
  let assert Ok(record) = sys.read_file(coach.record_path(id))
  assert string.contains(record, "\"ev\":\"ask\"")
  assert string.contains(record, "\"concept\":\"linked-list-pointers\"")
  assert string.contains(record, "Yes: one case passes an empty list.")
  // The next step asks again; esc skips it.
  let m = press(m, ["n"])
  assert app.context(m) == keymap.DrillChat
  let m = press(m, ["esc"])
  let assert Some(s) = m.sitting
  assert s.chat == None
  assert s.index == 1
  // The first step's result counts the question.
  let assert Some(session) = s.concept
  let assert [first] = session.played
  assert first.asked == 1
  let m = press(m, ["ctrl+c"])
  assert m.quit
  use _ <- promise.map(sleep(200))
  let _ = coach_messages()
  sys.remove_dir(dir)
}

pub fn the_chat_can_be_turned_off_test() -> Nil {
  let m = fresh()
  assert m.guest.concepts.settings.chat_concepts
  assert !m.guest.concepts.settings.chat_drills
  // Settings window: k and K.
  let m = app.open_guest(m, "NeetCode 150") |> press(["ctrl+a", "5"])
  let m = press(m, ["k", "K"])
  assert !m.guest.concepts.settings.chat_concepts
  assert m.guest.concepts.settings.chat_drills
}

// --- the groups ---------------------------------------------------------------------

const amplitude = "Amplitude Tech Screen"

fn ids(concepts: List(catalogue.Concept)) -> List(String) {
  list.map(concepts, fn(c) { c.id })
}

pub fn the_groups_come_in_a_fixed_order_easiest_first_test() -> Nil {
  assert concept.groups() == [amplitude, "Concepts"]
  assert ids(concept.in_group(amplitude))
    == [
      "dictionary-encoding", "counting-events", "dedupe-sort-group",
      "linked-list-pointers", "snake", "trees-and-cycles",
      "recursion-over-values",
    ]
  // Snake is in both groups, and not in this group's easiest-first list:
  // after the named ones.
  assert ids(concept.in_group("Concepts"))
    == ["linked-list-pointers", "binary-search", "tree-traversal", "snake"]
  assert concept.next_group(amplitude) == "Concepts"
  assert concept.next_group("Concepts") == amplitude
}

pub fn s_switches_group_and_the_choice_is_kept_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["c"])
  assert m.concept_group == amplitude
  assert list.map(app.concept_rows(m), fn(row) { { row.0 }.id })
    |> list.first
    == Ok("dictionary-encoding")
  assert keymap.resolve(keymap.ConceptList, prefix, "s") == Ok(keymap.NextGroup)
  assert list.any(
    keymap.hints(keymap.ConceptList, prefix, keymap.Border),
    fn(row) { row.label == "s" && row.hint == "group" },
  )
  // Down the list, then s: the other group, from its top.
  let m = press(m, ["j", "j", "s"])
  assert m.concept_group == "Concepts"
  assert m.concepts == Some(0)
  assert list.length(app.concept_rows(m)) == 4
  // The cursor stays in the group: four rows, no further.
  let m = press(m, ["j", "j", "j", "j", "j"])
  assert m.concepts == Some(3)
  let m = press(m, ["k", "k", "k"])
  // Closed and opened again: still Concepts.
  let m = press(m, ["esc", "c"])
  assert m.concept_group == "Concepts"
  let m = press(m, ["enter"])
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  assert session.id == "linked-list-pointers"
}

pub fn a_concept_in_two_groups_is_one_concept_test() -> Nil {
  let state =
    coachd.State(
      score: 0.42,
      help: 6,
      questions: 3,
      last_e: None,
      sessions: 1,
      in_session: False,
      session_score_start: 0.0,
      recent: [],
    )
  let m = app.open_guest(fresh(), "NeetCode 150")
  let m =
    app.Model(
      ..m,
      coachd: coachd.heard(m.coachd, "linked-list-pointers", state),
    )
  let row_of = fn(m: app.Model) {
    let assert Ok(#(c, card)) =
      list.find(app.concept_rows(m), fn(row) {
        { row.0 }.id == "linked-list-pointers"
      })
    #(c, card, coachd.row_text(app.concept_state(m, c.id)))
  }
  let m = press(m, ["c"])
  let in_amplitude = row_of(m)
  let m = press(m, ["s"])
  assert m.concept_group == "Concepts"
  assert row_of(m) == in_amplitude
  assert in_amplitude.2 == "42% · help 6"
}
