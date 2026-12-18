import coachd/event
import coachd/state.{type State}
import coachd/understanding
import gleam/dict
import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import waggle.{type Logged, Logged}

fn close(a: Float, b: Float) -> Bool {
  float.absolute_value(a -. b) <. 0.000001
}

fn ev(id: Int, kind: String, fields: List(#(String, json.Json))) -> String {
  json.object([
    #("id", json.string("s1-" <> int.to_string(id))),
    #("concept", json.string("binary-search")),
    #("session", json.string("s1")),
    #("at", json.int(1_700_000_000_000 + id)),
    #("type", json.string(kind)),
    ..fields
  ])
  |> json.to_string
}

fn finished(id: Int, stem: String, rating: Int, runs_to_pass: Int) -> String {
  ev(id, "question_finished", [
    #("stem", json.string(stem)),
    #("rating", json.int(rating)),
    #("runs_to_pass", json.int(runs_to_pass)),
    #("runs_total", json.int(runs_to_pass)),
    #("asked_hints", json.int(0)),
    #("auto_hints", json.int(0)),
    #("seconds", json.int(42)),
    #("skipped", json.bool(False)),
  ])
}

/// Fold as a run does: each event under its own id (as the daemon appends
/// it), a repeated id dropped by waggle.
fn fold(events: List(String)) -> State {
  waggle.fold_logged(
    logged(events),
    state.init("binary-search"),
    state.apply_logged,
  )
}

fn logged(events: List(String)) -> List(Logged(String)) {
  list.index_map(events, fn(text, i) {
    let id =
      json.parse(text, decode.at(["id"], decode.string)) |> result.unwrap("")
    Logged(id:, at: 0, n: i + 1, event: text)
  })
}

fn started(id: Int, r: Float) -> String {
  ev(id, "session_started", [#("r", json.float(r))])
}

/// Three questions rated 8, first-run pass, no hints.
fn worked_example() -> List(String) {
  [
    started(0, 1.0),
    ev(1, "question_started", [
      #("stem", json.string("cbs01")),
      #("help", json.int(10)),
    ]),
    ev(2, "ran", [
      #("stem", json.string("cbs01")),
      #("passed", json.bool(True)),
      #("failing", json.int(0)),
      #("followup", json.null()),
    ]),
    finished(3, "cbs01", 8, 1),
    finished(4, "cbs02", 8, 1),
    finished(5, "cbs03", 8, 1),
  ]
}

pub fn init_test() {
  let s = state.init("binary-search")
  assert s.score == 0.0
  assert s.help == 10
  assert s.questions == 0
}

pub fn worked_example_test() {
  let events = worked_example()
  let scores =
    list.scan(events, state.init("binary-search"), state.apply_json)
    |> list.map(fn(s) { #(s.score, s.help) })
  // session_started, question_started, ran leave U at 0 and help at 10.
  let assert [#(0.0, 10), #(0.0, 10), #(0.0, 10), a, b, c] = scores
  assert close(a.0, 0.44) && a.1 == 8
  assert close(b.0, 0.66) && b.1 == 6
  assert close(c.0, 0.77) && c.1 == 4
  let s = fold(events)
  assert s.questions == 3
  assert s.sessions == 1
  assert s.in_session
  assert close(s.last_e, 0.88)
  assert list.map(s.recent, fn(r) { r.stem }) == ["cbs03", "cbs02", "cbs01"]
}

pub fn no_card_means_no_forgetting_test() {
  // A second session with r = 1 (no card) keeps U where it was.
  let s = fold(list.append(worked_example(), [started(6, 1.0)]))
  assert close(s.score, 0.77)
  assert close(s.session_score_start, 0.77)
  assert s.help == 4
  assert s.sessions == 2
}

pub fn forgetting_at_session_start_test() {
  let s =
    fold(
      list.append(worked_example(), [
        ev(6, "session_ended", [
          #("fsrs_rating", json.int(3)),
          #("due_at", json.int(0)),
        ]),
        started(7, 0.5),
      ]),
    )
  // .77·(0.5 + 0.25) = .5775; target round(4.225) = 4, help was 4.
  assert close(s.score, 0.5775)
  assert close(s.session_score_start, 0.5775)
  assert s.help == 4
  assert s.in_session
}

pub fn lapse_triggers_fast_return_test() {
  // After the worked example (U .77, help 4, 3 questions) a failed question
  // rated 2: e = .12, more than .2 below U, so help jumps to target + 2.
  let lapse =
    ev(6, "question_finished", [
      #("stem", json.string("cbs04")),
      #("rating", json.int(2)),
      #("runs_to_pass", json.null()),
      #("runs_total", json.int(4)),
      #("asked_hints", json.int(1)),
      #("auto_hints", json.int(2)),
      #("seconds", json.float(300.5)),
      #("skipped", json.bool(False)),
    ])
  let s = fold(list.append(worked_example(), [lapse]))
  assert close(s.last_e, 0.12)
  assert close(s.score, 0.575)
  assert s.help == 6
  let assert [latest, ..] = s.recent
  assert latest.runs_to_pass == None
}

pub fn overconfidence_cap_test() {
  let s = fold([started(0, 1.0), finished(1, "cbs01", 10, 6)])
  assert close(s.last_e, 0.55)
  assert close(s.score, 0.275)
}

pub fn followup_outcomes_test() {
  let outcome = fn(id, followup, outcome) {
    ev(id, "followup_outcome", [
      #("stem", json.string("cbs05")),
      #("followup", json.string(followup)),
      #("outcome", json.string(outcome)),
    ])
  }
  let s =
    fold([
      started(0, 1.0),
      ev(1, "question_started", [
        #("stem", json.string("cbs05")),
        #("help", json.int(10)),
      ]),
      ev(2, "followup_offered", [
        #("stem", json.string("cbs05")),
        #("followup", json.string("log-n")),
      ]),
      outcome(3, "log-n", "passed"),
      outcome(4, "no-space", "declined"),
      finished(5, "cbs05", 8, 1),
    ])
  assert close(s.last_e, 0.898)
  let assert [r] = s.recent
  assert r.followups
    == [#("log-n", understanding.Passed), #("no-space", understanding.Declined)]
  // Outcomes belong to their question: the next one starts clean.
  let s = list.fold([finished(6, "cbs06", 8, 1)], s, state.apply_json)
  assert close(s.last_e, 0.88)

  let failed =
    fold([
      started(0, 1.0),
      outcome(1, "log-n", "failed"),
      finished(2, "cbs05", 8, 1),
    ])
  assert close(failed.last_e, 0.83)
  let met =
    fold([
      started(0, 1.0),
      outcome(1, "log-n", "met_already"),
      finished(2, "cbs05", 8, 1),
    ])
  assert close(met.last_e, 0.898)
}

pub fn repeated_ids_are_skipped_test() {
  let once = fold(worked_example())
  let twice = fold(list.append(worked_example(), worked_example()))
  assert once == twice
  // Same id, different content: still skipped.
  let again = fold(list.append(worked_example(), [finished(3, "cbs09", 0, 9)]))
  assert again == once
}

pub fn unknown_events_are_ignored_test() {
  let s = fold(worked_example())
  let unknowns = [
    ev(90, "brand_new_type", [#("stem", json.string("x"))]),
    // A known type missing a field it needs.
    ev(91, "question_finished", []),
    "not json at all",
    "{\"type\":\"session_started\"}",
    "[1,2,3]",
  ]
  let after = list.fold(unknowns, s, state.apply_json)
  // Nothing changes, and no state line is owed.
  assert after == s
  assert !list.any(unknowns, event.counts)
  // Unknown fields on a known event are ignored, not an error.
  let extra =
    ev(92, "session_ended", [
      #("fsrs_rating", json.int(3)),
      #("due_at", json.int(0)),
      #("mood", json.string("great")),
    ])
  assert !{ state.apply_json(s, extra) }.in_session
}

pub fn skipped_question_without_rating_changes_nothing_test() {
  let s = fold(worked_example())
  let skip =
    ev(7, "question_finished", [
      #("stem", json.string("cbs04")),
      #("rating", json.null()),
      #("runs_to_pass", json.null()),
      #("runs_total", json.int(0)),
      #("asked_hints", json.int(0)),
      #("auto_hints", json.int(0)),
      #("seconds", json.int(3)),
      #("skipped", json.bool(True)),
    ])
  let after = state.apply_json(s, skip)
  assert after.score == s.score
  assert after.help == s.help
  assert after.questions == s.questions
  assert after.recent == s.recent
}

pub fn recent_keeps_ten_test() {
  let events =
    int.range(from: 1, to: 15, with: [], run: fn(acc, i) {
      [finished(i, "q" <> int.to_string(i), 7, 1), ..acc]
    })
    |> list.reverse
  let s = fold(events)
  assert s.questions == 14
  assert list.length(s.recent) == 10
  let assert [newest, ..] = s.recent
  assert newest.stem == "q14"
}

pub fn judge_said_test() {
  let s =
    fold([
      ev(1, "judge_said", [
        #("stem", json.string("cbs05")),
        #("approach", json.string("linear scan")),
        #("note", json.string("Reached for a loop before the halves.")),
      ]),
    ])
  assert s.judge_notes
    == [
      state.JudgeNote(
        "cbs05",
        "linear scan",
        "Reached for a loop before the halves.",
      ),
    ]
  assert s.score == 0.0
  // An answer with no approach and no note adds no note; a failed judge
  // changes nothing at all.
  let said =
    ev(2, "judge_said", [
      #("stem", json.string("cbs06")),
      #("approach", json.string("")),
      #("note", json.string("")),
      #("pick", json.null()),
    ])
  let failed =
    ev(3, "judge_failed", [
      #("stem", json.string("cbs07")),
      #("pick", json.string("log-n")),
      #("why", json.string("timed out")),
    ])
  let s2 = list.fold([said, failed], s, state.apply_json)
  assert s2.judge_notes == s.judge_notes
  // The answer still owes a state line; the failure doesn't.
  assert event.counts(said) && !event.counts(failed)
}

pub fn floats_written_as_integers_test() {
  // JavaScript writes 1.0 as 1.
  let s =
    fold([
      "{\"id\":\"a\",\"concept\":\"c\",\"session\":\"s\",\"at\":1,\"type\":\"session_started\",\"r\":1}",
      finished(2, "cbs01", 8, 1),
    ])
  assert s.sessions == 1
  assert close(s.score, 0.44)
}

pub fn state_json_test() {
  let s = fold(list.take(worked_example(), 4))
  let text = json.to_string(state.to_json(s))
  assert text
    == "{\"score\":0.44,\"help\":8,\"questions\":1,\"last_e\":0.88,\"sessions\":1,\"in_session\":true,\"session_score_start\":0.0,\"recent\":[{\"stem\":\"cbs01\",\"rating\":8,\"e\":0.88,\"runs_to_pass\":1,\"asked_hints\":0,\"followups\":[],\"skipped\":false}]}"
}

pub fn event_decoder_reads_every_type_test() {
  let assert event.Event(
    concept: "binary-search",
    session: "s1",
    body: event.HelpNudged(stem: "cbs01", delta: -1),
    at: 1_700_000_000_001,
  ) =
    event.from_json(
      ev(1, "help_nudged", [
        #("stem", json.string("cbs01")),
        #("delta", json.int(-1)),
      ]),
    )
  let assert event.Event(
    body: event.Ran(
      stem: "x",
      passed: False,
      failing: 2,
      failing_cases: [],
      followup: Some("log-n"),
    ),
    ..,
  ) =
    event.from_json(
      ev(2, "ran", [
        #("stem", json.string("x")),
        #("passed", json.bool(False)),
        #("failing", json.int(2)),
        #("followup", json.string("log-n")),
      ]),
    )
  let assert event.Event(body: event.Hint(stem: "x", asked: True), ..) =
    event.from_json(
      ev(3, "hint", [#("stem", json.string("x")), #("asked", json.bool(True))]),
    )
  Nil
}

/// A log that exercises every number of the formula: runs and hints,
/// the overconfidence cap, follow-ups passed, failed and met, a slip and
/// its fast return, forgetting. Its state was taken from the code before the
/// numbers moved into `understanding.Params` (T418): replaying it with the
/// defaults must still give exactly this.
pub fn old_log_replays_to_the_same_state_test() {
  let q = fn(id, stem, rating, runs, hints) {
    ev(id, "question_finished", [
      #("stem", json.string(stem)),
      #("rating", json.int(rating)),
      #("runs_to_pass", case runs {
        0 -> json.null()
        n -> json.int(n)
      }),
      #("runs_total", json.int(runs)),
      #("asked_hints", json.int(hints)),
      #("auto_hints", json.int(0)),
      #("seconds", json.int(30)),
      #("skipped", json.bool(False)),
    ])
  }
  let outcome = fn(id, stem, followup, outcome) {
    ev(id, "followup_outcome", [
      #("stem", json.string(stem)),
      #("followup", json.string(followup)),
      #("outcome", json.string(outcome)),
    ])
  }
  let s =
    fold([
      started(1, 1.0),
      q(2, "a", 8, 1, 0),
      outcome(3, "b", "log-n", "passed"),
      q(4, "b", 9, 2, 1),
      outcome(5, "c", "rec", "failed"),
      q(6, "c", 10, 6, 0),
      outcome(7, "d", "x", "met_already"),
      q(8, "d", 7, 1, 2),
      q(9, "e", 2, 0, 0),
      ev(10, "session_ended", [#("fsrs_rating", json.int(2))]),
      started(11, 0.6),
      q(12, "f", 6, 3, 1),
      outcome(13, "g", "y", "declined"),
      q(14, "g", 9, 1, 0),
    ])
  assert json.to_string(state.to_json(s))
    == "{\"score\":0.59687736,\"help\":4,\"questions\":7,\"last_e\":0.9400000000000001,\"sessions\":2,\"in_session\":true,\"session_score_start\":0.38546400000000003,\"recent\":[{\"stem\":\"g\",\"rating\":9,\"e\":0.9400000000000001,\"runs_to_pass\":1,\"asked_hints\":0,\"followups\":[{\"id\":\"y\",\"outcome\":\"declined\"}],\"skipped\":false},{\"stem\":\"f\",\"rating\":6,\"e\":0.6,\"runs_to_pass\":3,\"asked_hints\":1,\"followups\":[],\"skipped\":false},{\"stem\":\"e\",\"rating\":2,\"e\":0.12,\"runs_to_pass\":null,\"asked_hints\":0,\"followups\":[],\"skipped\":false},{\"stem\":\"d\",\"rating\":7,\"e\":0.779,\"runs_to_pass\":1,\"asked_hints\":2,\"followups\":[{\"id\":\"x\",\"outcome\":\"met_already\"}],\"skipped\":false},{\"stem\":\"c\",\"rating\":10,\"e\":0.5,\"runs_to_pass\":6,\"asked_hints\":0,\"followups\":[{\"id\":\"rec\",\"outcome\":\"failed\"}],\"skipped\":false},{\"stem\":\"b\",\"rating\":9,\"e\":0.8640000000000001,\"runs_to_pass\":2,\"asked_hints\":1,\"followups\":[{\"id\":\"log-n\",\"outcome\":\"passed\"}],\"skipped\":false},{\"stem\":\"a\",\"rating\":8,\"e\":0.88,\"runs_to_pass\":1,\"asked_hints\":0,\"followups\":[],\"skipped\":false}]}"
}

pub fn failing_cases_and_coach_words_are_kept_test() {
  let ran = fn(id, labels: List(String)) {
    ev(id, "ran", [
      #("stem", json.string("cbs01")),
      #("passed", json.bool(False)),
      #("failing", json.int(list.length(labels))),
      #("failing_cases", json.array(labels, json.string)),
      #("followup", json.null()),
    ])
  }
  let said = fn(id, line) {
    ev(id, "coach_said", [
      #("stem", json.string("cbs01")),
      #("line", line),
      #("text", json.string("look at mid " <> int.to_string(id))),
    ])
  }
  let base = worked_example()
  let richer =
    list.flatten([
      [ran(100, ["empty", "one item"]), ran(101, ["empty"])],
      int.range(from: 224, to: 199, with: [], run: fn(acc, id) {
        [said(id, json.int(3)), ..acc]
      }),
      [said(300, json.null())],
      base,
    ])
  let plain = fold(base)
  let s = fold(richer)
  // Score and help don't move: old logs replay to the same numbers.
  assert s.score == plain.score && s.help == plain.help
  assert s.questions == plain.questions && s.recent == plain.recent
  assert s.failing_cases
    == dict.from_list([
      #("empty", state.Failing(2, ["cbs01"])),
      #("one item", state.Failing(1, ["cbs01"])),
    ])
  // The last 20 of the coach's words, newest first.
  assert list.length(s.coach_hints) == 20
  let assert [newest, second, ..] = s.coach_hints
  assert newest == state.CoachHint("cbs01", None, "look at mid 300")
  assert second == state.CoachHint("cbs01", Some(3), "look at mid 224")
  // A ran from before v1.2 has no labels; a bad label list is ignored.
  let assert event.Event(body: event.Ran(failing_cases: [], ..), ..) =
    event.from_json(
      "{\"id\":\"a\",\"concept\":\"c\",\"type\":\"ran\",\"stem\":\"x\",\"passed\":true,\"failing_cases\":7}",
    )
  Nil
}

pub fn due_at_and_last_practised_are_kept_test() {
  let s = fold(worked_example())
  assert s.due_at == None
  assert s.last_practised == Some(1_700_000_000_005)
  let ended = fn(id, fields) {
    ev(id, "session_ended", [#("fsrs_rating", json.int(3)), ..fields])
  }
  let s =
    fold(
      list.append(worked_example(), [
        ended(50, [#("due_at", json.int(1_766_000_000_000))]),
      ]),
    )
  assert s.due_at == Some(1_766_000_000_000)
  // One without a due date keeps the last; a question finished unrated
  // still counts as practice; a repeated label in one run is one run.
  let s =
    list.fold(
      [
        ended(51, []),
        ev(52, "question_finished", [
          #("stem", json.string("x")),
          #("rating", json.null()),
        ]),
        ev(53, "ran", [
          #("stem", json.string("x")),
          #("passed", json.bool(False)),
          #("failing_cases", json.array(["a", "a"], json.string)),
        ]),
        ev(54, "ran", [
          #("stem", json.string("y")),
          #("passed", json.bool(False)),
          #("failing_cases", json.array(["a"], json.string)),
        ]),
      ],
      s,
      state.apply_json,
    )
  assert s.due_at == Some(1_766_000_000_000)
  assert s.last_practised == Some(1_700_000_000_052)
  assert dict.get(s.failing_cases, "a") == Ok(state.Failing(2, ["x", "y"]))
}

/// v1.4: the coach naming the same issue again and again on a question
/// (`coach_repeated`) is kept, one entry per question and line, for the
/// memory page's recurring mistakes; it moves neither score nor help.
pub fn coach_repeats_are_kept_test() {
  let repeated = fn(id, stem, line, times) {
    ev(id, "coach_repeated", [
      #("stem", json.string(stem)),
      #("line", line),
      #("text", json.string("for...in gives indexes " <> int.to_string(id))),
      #("times", json.int(times)),
    ])
  }
  let base = worked_example()
  let s =
    fold(
      list.append(base, [
        repeated(400, "amp37_first_seen_map", json.int(4), 2),
        repeated(401, "amp37_first_seen_map", json.int(4), 3),
        repeated(402, "amp13_dictionary_encoding", json.null(), 2),
      ]),
    )
  let plain = fold(base)
  assert s.score == plain.score && s.help == plain.help
  assert s.repeats
    == [
      state.Repeat(
        "amp13_dictionary_encoding",
        None,
        "for...in gives indexes 402",
        2,
      ),
      state.Repeat(
        "amp37_first_seen_map",
        Some(4),
        "for...in gives indexes 401",
        3,
      ),
    ]
  assert event.counts(repeated(403, "x", json.null(), 2))
  // Without `times` it doesn't read, and is ignored.
  assert !event.counts(ev(404, "coach_repeated", [#("stem", json.string("x"))]))
}
