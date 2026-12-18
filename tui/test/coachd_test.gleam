//// The coach daemon's client: reading its lines, the rules over its state,
//// and whole concept sessions by key presses with a fake daemon
//// (`test/fake_coachd.mjs`, which writes down every line it is sent) and
//// with the daemon off (every event in `pending.jsonl`).

import concepts_list
import etui/geometry
import fsrs
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
import gleamdrill_tui/keymap
import gleamdrill_tui/runtime
import gleamdrill_tui/screen
import gleamdrill_tui/store
import gleamdrill_tui/sys

const prefix = "ctrl+a"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

fn fresh() -> app.Model {
  app.new(store.empty_guest(), False, prefix)
}

/// A session of concept `id`, from the concepts list.
fn start(m: app.Model, id: String) -> app.Model {
  concepts_list.pick(m, id) |> press(["enter"])
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

fn run(passed: Bool) -> web.RunState {
  web.Ran(
    web.Cases([
      web.CaseResult(label: "one", expected: "1", actual: "1", passed: True),
      web.CaseResult(label: "two", expected: "2", actual: "3", passed:),
    ]),
    "",
  )
}

fn ran(m: app.Model, passed: Bool) -> app.Model {
  let assert Some(s) = m.sitting
  app.received(m, app.RunFinished(s.run_id, run(passed))).0
}

fn session(m: app.Model) -> app.Session {
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  session
}

/// The daemon's lines (and the coach's) that came in, received.
fn deliver(m: app.Model) -> app.Model {
  list.fold(runtime.take_posted(), m, fn(m, msg) { app.received(m, msg).0 })
}

/// An event as a test reads it: its type and its fields.
type Event {
  Event(id: String, session: String, kind: String, line: String)
}

fn event_decoder() -> decode.Decoder(Event) {
  use id <- decode.field("id", decode.string)
  use session <- decode.field("session", decode.string)
  use kind <- decode.field("type", decode.string)
  decode.success(Event(id, session, kind, ""))
}

/// The events of one session in `lines` (bare events, or `append` lines).
fn events_of(lines: List(String), key: String) -> List(Event) {
  list.filter_map(lines, fn(line) {
    let bare = json.parse(line, event_decoder())
    let wrapped = json.parse(line, decode.at(["event"], event_decoder()))
    case bare, wrapped {
      Ok(e), _ | _, Ok(e) -> Ok(Event(..e, line:))
      _, _ -> Error(Nil)
    }
  })
  |> list.filter(fn(e) { e.session == key })
}

fn lines_of(path: String) -> List(String) {
  case sys.read_file(path) {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
}

fn has(e: Event, field: String) -> Bool {
  string.contains(e.line, field)
}

// --- the lines ------------------------------------------------------------------------

pub fn the_daemon_s_lines_read_test() -> Nil {
  // An older daemon lists no capabilities; v1.3 lists them.
  assert coachd.parse("{\"type\":\"ready\",\"protocol\":1}")
    == coachd.Said(1, [])
  assert coachd.parse(
      "{\"type\":\"ready\",\"protocol\":1,\"version\":\"1.3\",\"capabilities\":[\"history\",\"coach\"]}",
    )
    == coachd.Said(1, ["history", "coach"])
  assert coachd.parse(
      "{\"type\":\"coach_reply\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"s\",\"text\":\"{}\",\"error\":false,\"line\":null}",
    )
    == coachd.CoachReply("c7", "{}", False)
  assert coachd.parse(
      "{\"type\":\"coach_status\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"s\",\"status\":\"error\",\"message\":\"gone\"}",
    )
    == coachd.CoachStatus("c7", "error", "gone")
  let assert coachd.StateOf("binary-search", Some("r12"), state) =
    coachd.parse(
      "{\"type\":\"state\",\"concept\":\"binary-search\",\"req\":\"r12\",\"state\":"
      <> "{\"score\":0.44,\"help\":8,\"questions\":1,\"last_e\":0.88,\"sessions\":1,"
      <> "\"in_session\":true,\"session_score_start\":0,\"recent\":[{\"stem\":\"a\","
      <> "\"rating\":8,\"e\":0.88,\"runs_to_pass\":1,\"asked_hints\":0,"
      <> "\"followups\":[{\"id\":\"log-n\",\"outcome\":\"passed\"}],\"skipped\":false}]}}",
    )
  assert state.score == 0.44 && state.help == 8 && state.in_session
  assert state.session_score_start == 0.0
  assert state.recent
    == [coachd.Recent("a", Some(8), Some(0.88), Some(1), 0, False)]
  // An unprompted state has no req; an unknown type or a bad line is
  // ignored, never an error.
  let assert coachd.StateOf(_, None, _) =
    coachd.parse(
      "{\"type\":\"state\",\"concept\":\"x\",\"req\":null,\"state\":{}}",
    )
  assert coachd.parse("{\"type\":\"judge_said\"}") == coachd.Unknown
  assert coachd.parse("not json") == coachd.Unknown
  assert coachd.parse(
      "{\"type\":\"followup\",\"req\":\"r13\",\"pick\":\"log-n\",\"ask\":null,\"source\":\"default\"}",
    )
    == coachd.Followup("r13", Some("log-n"), None)
}

pub fn an_event_carries_the_common_fields_test() -> Nil {
  let event =
    coachd.event(
      id: "17-3",
      concept: "binary-search",
      session: "17",
      at: 99,
      kind: "hint",
      fields: [#("stem", json.string("s1")), #("asked", json.bool(True))],
      floats: [],
    )
  assert coachd.append_line(event)
    == "{\"op\":\"append\",\"event\":{\"id\":\"17-3\",\"concept\":\"binary-search\","
    <> "\"session\":\"17\",\"at\":99,\"type\":\"hint\",\"stem\":\"s1\",\"asked\":true}}"
  // A float keeps its decimal point, whole or not.
  let started =
    coachd.event(
      id: "17-1",
      concept: "c",
      session: "17",
      at: 1,
      kind: "session_started",
      fields: [],
      floats: [#("r", 1.0)],
    )
  assert string.ends_with(started, ",\"type\":\"session_started\",\"r\":1.0}")
  let assert Ok(_) = json.parse(started, decode.at(["r"], decode.float))
  assert coachd.get_line("r1", "snake")
    == "{\"op\":\"get\",\"req\":\"r1\",\"concept\":\"snake\"}"
}

pub fn the_list_shows_score_and_help_test() -> Nil {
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
  assert coachd.row_text(Some(state)) == "42% · help 6"
  assert coachd.row_text(None) == "—"
}

pub fn evidence_is_the_newest_recent_in_order_test() -> Nil {
  let recent = fn(stem, e) { coachd.Recent(stem, Some(5), e, None, 0, False) }
  let state =
    coachd.State(
      score: 0.5,
      help: 5,
      questions: 3,
      last_e: None,
      sessions: 2,
      in_session: True,
      session_score_start: 0.3,
      recent: [
        recent("b", Some(0.7)),
        recent("a", Some(0.4)),
        recent("z", None),
      ],
    )
  let assert Ok([b, a]) = coachd.evidence(state, ["b", "a"])
  assert b.e == Some(0.7) && a.e == Some(0.4)
  assert coachd.evidence(state, []) == Ok([])
  // Not caught up: the newest isn't this session's last question.
  assert coachd.evidence(state, ["c", "b", "a"]) == Error(Nil)
}

pub fn the_card_is_graded_by_the_mean_test() -> Nil {
  assert app.grade_of_mean(0.39) == fsrs.Again
  assert app.grade_of_mean(0.4) == fsrs.Hard
  assert app.grade_of_mean(0.59) == fsrs.Hard
  assert app.grade_of_mean(0.6) == fsrs.Good
  assert app.grade_of_mean(0.84) == fsrs.Good
  assert app.grade_of_mean(0.85) == fsrs.Easy
}

pub fn starting_waits_for_ready_and_retries_a_few_times_test() -> Nil {
  let d = coachd.blank(coachd.NotStarted, #("sh", []))
  assert coachd.should_start(d, 0)
  let d = coachd.Daemon(..d, process: coachd.Starting(1, 1000))
  assert !coachd.timed_out(d, 6000)
  assert coachd.timed_out(d, 6001)
  // Died twice: again after a while; the third time, it stays down.
  let d = coachd.Daemon(..d, process: coachd.Failed(0, "x"), failures: 2)
  assert !coachd.should_start(d, 4999)
  assert coachd.should_start(d, 5000)
  assert !coachd.is_off(d)
  let d = coachd.Daemon(..d, failures: 3)
  assert !coachd.should_start(d, 99_999)
  assert coachd.is_off(d)
}

// --- a session with the daemon off ----------------------------------------------------

pub fn with_the_daemon_off_events_go_to_pending_test() -> Nil {
  // The tests run with GLEAMDRILL_COACHD=0.
  let m =
    app.open_guest(fresh(), "NeetCode 150")
    |> concepts_list.pick("binary-search")
  assert coachd.is_off(m.coachd)
  let m = press(m, ["enter"])
  let first = session(m)
  let key = int.to_string(first.started)
  // No help level is known: the strip shows none, and says the daemon is off.
  assert app.help_level(first) == None
  let assert Some(s) = m.sitting
  let assert Some(_) = app.layout(m, s, sys_area()).coach
  // A failing run, a passing one, a nudge down, then n: the rating.
  let m = ran(m, False) |> ran(True) |> press(["-"])
  assert session(m).nudge == -1
  assert m.message == Some("help 9 for this question")
  let m = press(m, ["n"])
  assert app.context(m) == keymap.ConceptRate
  // t is 10.
  let m = press(m, ["t"])
  assert app.context(m) == keymap.DrillStep(revealed: False)
  // Skipped with no run: no rating screen.
  let m = press(m, ["n"])
  assert app.context(m) == keymap.DrillStep(revealed: False)
  assert session(m).played |> list.map(fn(r) { r.rating }) == [None, Some(10)]
  let m = press(m, ["ctrl+c"])
  assert m.quit
  let events = events_of(lines_of(coachd.pending_path()), key)
  assert list.map(events, fn(e) { e.kind })
    == [
      "session_started", "question_started", "ran", "ran", "help_nudged",
      "question_finished", "question_started", "question_finished",
      "question_started", "session_ended",
    ]
  // Ids number the session's events.
  assert list.map(events, fn(e) { e.id })
    == list.map([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], fn(n) {
      key <> "-" <> int.to_string(n)
    })
  let assert [started, q1, run1, run2, nudged, done1, _, done2, _, ended] =
    events
  assert has(started, "\"r\":1.0}")
  assert has(started, "\"concept\":\"binary-search\"")
  assert has(q1, "\"help\":10")
  assert has(run1, "\"passed\":false") && has(run1, "\"failing\":1")
  assert has(run1, "\"followup\":null")
  assert has(run2, "\"passed\":true") && has(run2, "\"failing\":0")
  assert has(nudged, "\"delta\":-1")
  assert has(done1, "\"rating\":10") && has(done1, "\"runs_to_pass\":2")
  assert has(done1, "\"runs_total\":2") && has(done1, "\"skipped\":false")
  assert has(done1, "\"asked_hints\":0") && has(done1, "\"auto_hints\":0")
  assert has(done2, "\"rating\":null") && has(done2, "\"runs_to_pass\":null")
  assert has(done2, "\"runs_total\":0") && has(done2, "\"skipped\":true")
  // Quitting mid-session reviewed the card by the one rating: easy.
  assert has(ended, "\"fsrs_rating\":4")
  let assert Some(card) = concept.card_for(m.guest.concepts, "binary-search")
  assert card.last_rating == Some(fsrs.Easy)
}

fn sys_area() -> geometry.Rect {
  geometry.rect_new(0, 0, 140, 39)
}

// --- a session with a fake daemon -----------------------------------------------------

fn with_fake(told: String, mute: Bool) -> app.Model {
  set_env("GLEAMDRILL_COACHD", "1")
  set_env("GLEAMDRILL_COACHD_CMD", "node test/fake_coachd.mjs " <> told)
  set_env("FAKE_COACHD_MUTE", case mute {
    True -> "1"
    False -> ""
  })
  let m = app.open_guest(fresh(), "NeetCode 150")
  set_env("GLEAMDRILL_COACHD", "0")
  set_env("GLEAMDRILL_COACHD_CMD", "exit 0")
  m
}

pub fn a_session_with_the_daemon_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-fake-coachd-")
  let told = dir <> "/told"
  let _ = runtime.take_posted()
  let m = with_fake(told, False)
  set_env("FAKE_COACHD_MUTE", "")
  // The concepts list starts it, and asks for every concept once it's up.
  let m = concepts_list.pick(m, "binary-search")
  let assert coachd.Starting(_, _) = m.coachd.process
  use _ <- promise.await(sleep(500))
  let m = deliver(m)
  assert coachd.is_ready(m.coachd)
  use _ <- promise.await(sleep(200))
  let m = deliver(m)
  assert dict.size(m.coachd.states) == list.length(concept.all())
  assert coachd.row_text(app.concept_state(m, "binary-search"))
    == "0% · help 10"
  // A session: the first question waits for the state after
  // session_started (forgetting may move the help level).
  let m = press(m, ["enter"])
  let key = int.to_string(session(m).started)
  assert !session(m).announced
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  assert session(m).announced
  assert app.help_level(session(m)) == Some(10)
  // A pass on the second run; + can't go past 10, - can.
  let m = ran(m, False) |> ran(True) |> press(["+"])
  assert m.message == Some("help is at 10 already")
  let m = press(m, ["-"])
  assert app.help_level(session(m)) == Some(9)
  // Through the prefix too, as when nvim has the keys.
  let m = press(m, ["ctrl+a", "+"])
  assert app.help_level(session(m)) == Some(10)
  // Rated 8: the next question waits for the daemon's word, which moves
  // the score to 40% and help to 6.
  let m = press(m, ["n", "8"])
  assert !session(m).announced
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  assert session(m).announced
  assert app.help_level(session(m)) == Some(6)
  let assert [app.Finished(e: Some(e), rating: Some(8), ..)] =
    session(m).finished
  assert e == 0.8
  // Skipped with no run, then quit mid-session: the card is reviewed by the
  // daemon's evidence, and the daemon told.
  let m = press(m, ["n"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  let m = press(m, ["ctrl+c"])
  assert m.quit
  let assert Some(ended) = session(m).ended
  assert ended.evidence && ended.mean == 0.8 && ended.rating == fsrs.Good
  assert ended.score == Some(#(0.0, 0.4, 6))
  use _ <- promise.map(sleep(400))
  let told_lines = lines_of(told)
  let events = events_of(told_lines, key)
  assert list.map(events, fn(e) { e.kind })
    == [
      "session_started", "question_started", "ran", "ran", "help_nudged",
      "help_nudged", "question_finished", "question_started",
      "question_finished", "question_started", "session_ended",
    ]
  let assert [_, _, run1, run2, down, up, _, q2, skipped, _, ended_event] =
    events
  // Runs name their failing cases (v1.2).
  assert has(run1, "\"failing\":1,\"failing_cases\":[\"two\"]")
  assert has(run2, "\"failing\":0,\"failing_cases\":[]")
  assert has(down, "\"delta\":-1") && has(up, "\"delta\":1")
  assert has(q2, "\"help\":6")
  assert has(skipped, "\"skipped\":true")
  assert has(ended_event, "\"fsrs_rating\":3")
    && has(ended_event, "\"due_at\":")
  // Every event went as an append; the gets for the list; quit last.
  assert list.any(told_lines, string.starts_with(_, "{\"op\":\"get\""))
  assert list.last(told_lines) == Ok("{\"op\":\"quit\"}")
  // Nothing went to pending while it ran.
  assert events_of(lines_of(coachd.pending_path()), key) == []
  sys.remove_dir(dir)
}

pub fn a_daemon_that_never_says_ready_is_off_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-fake-coachd-")
  let _ = runtime.take_posted()
  let m = with_fake(dir <> "/told", True)
  set_env("FAKE_COACHD_MUTE", "")
  let m = start(m, "binary-search")
  let key = int.to_string(session(m).started)
  let assert coachd.Starting(id, since) = m.coachd.process
  // Five seconds on: given up, and what was queued goes to pending.
  let m =
    app.Model(
      ..m,
      coachd: coachd.Daemon(
        ..m.coachd,
        process: coachd.Starting(id, since - 6000),
      ),
    )
  let #(m, changed) = app.update(m, 16)
  assert changed
  assert coachd.is_off(m.coachd)
  // The question went out, with no level known.
  assert session(m).announced
  assert app.help_level(session(m)) == None
  let kinds =
    events_of(lines_of(coachd.pending_path()), key)
    |> list.map(fn(e) { e.kind })
  assert kinds == ["session_started", "question_started"]
  let m = press(m, ["ctrl+c"])
  assert m.quit
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

// --- hints, asked or not ----------------------------------------------------------------

/// A coach that answers every turn with a hint.
fn hinting_coach(dir: String) -> String {
  let script = dir <> "/coach.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":null,\\\"text\\\":\\\"look at mid\\\"}\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  echo '" <> reply <> "'\ndone\n",
    )
  "sh " <> script
}

pub fn a_hint_asked_for_counts_apart_from_the_coach_s_own_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-hinting-coach-")
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", hinting_coach(dir))
  let m = app.open_guest(fresh(), "NeetCode 150")
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  // The chat comes first with the coach on: esc skips it (and sends the
  // daemon nothing).
  let m = start(m, "binary-search")
  assert app.context(m) == keymap.DrillChat
  let m = press(m, ["esc"])
  let key = int.to_string(session(m).started)
  // Asked for (c), then the coach's own after a run.
  let m = press(m, ["c"])
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert session(m).asked_hints == 1
  let m = ran(m, False)
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert session(m).auto_hints == 1
  let m = press(m, ["n", "3", "ctrl+c"])
  assert m.quit
  let events = events_of(lines_of(coachd.pending_path()), key)
  let hints = list.filter(events, fn(e) { e.kind == "hint" })
  let assert [asked, own] = hints
  assert has(asked, "\"asked\":true") && has(own, "\"asked\":false")
  let assert Ok(done) =
    list.find(events, fn(e) { e.kind == "question_finished" })
  assert has(done, "\"asked_hints\":1") && has(done, "\"auto_hints\":1")
  assert has(done, "\"rating\":3") && has(done, "\"runs_to_pass\":null")
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

/// A coach that answers every turn with a hint on line 3, `words` long.
fn wordy_coach(dir: String, words: String) -> String {
  let script = dir <> "/coach.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":3,\\\"text\\\":\\\""
    <> words
    <> "\\\"}\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  echo '" <> reply <> "'\ndone\n",
    )
  "sh " <> script
}

pub fn what_the_coach_said_reaches_the_daemon_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-coach-said-")
  let told = dir <> "/told"
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", wordy_coach(dir, string.repeat("ab ", 150)))
  let m = with_fake(told, False)
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  // The concepts list starts the daemon.
  let m = concepts_list.pick(m, "binary-search")
  use _ <- promise.await(sleep(500))
  let m = deliver(m)
  assert coachd.is_ready(m.coachd)
  use _ <- promise.await(sleep(200))
  // The chat comes first with the coach on: esc skips it.
  let m = deliver(m) |> press(["enter", "esc"])
  let key = int.to_string(session(m).started)
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  // Asked for: the strip shows the reply, and the daemon hears it.
  let m = press(m, ["c"])
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert session(m).asked_hints == 1
  let m = press(m, ["ctrl+c"])
  assert m.quit
  use _ <- promise.map(sleep(400))
  let events = events_of(lines_of(told), key)
  let assert [hint, said] =
    list.filter(events, fn(e) { e.kind == "hint" || e.kind == "coach_said" })
  assert hint.kind == "hint" && said.kind == "coach_said"
  assert has(said, "\"stem\":\"") && has(said, "\"line\":3")
  // The text, cut to 300 characters.
  assert has(said, "\"text\":\"" <> string.repeat("ab ", 100) <> "\"")
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

// --- evidence, a skipped question in the middle -----------------------------------------

pub fn a_skipped_question_doesn_t_break_the_evidence_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-fake-coachd-")
  let _ = runtime.take_posted()
  let m =
    with_fake(dir <> "/told", False) |> concepts_list.pick("binary-search")
  use _ <- promise.await(sleep(500))
  let m = deliver(m)
  let m = press(m, ["enter"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  let assert Some(s) = m.sitting
  let steps = list.length(s.refs)
  // Rated 8, skipped with no run, rated 4: the daemon's recent has only
  // the two rated ones.
  let m = ran(m, True) |> press(["n", "8"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m) |> press(["n"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m) |> ran(False) |> press(["n", "4"])
  use _ <- promise.await(sleep(300))
  let m = deliver(m)
  // Three steps: that was the last, and the card was reviewed once the
  // evidence came. Four: leaving with esc ↵ reviews it at once, as the
  // evidence is in.
  let m = case steps {
    3 -> m
    _ -> press(m, ["esc", "enter"])
  }
  let assert Some(ended) = session(m).ended
  assert ended.evidence
  assert ended.rating == fsrs.Good
  let assert [third, second, first] = session(m).finished
  assert third.e == Some(0.4) && second.e == None && first.e == Some(0.8)
  assert app.context(m) == keymap.DrillDone
  let m = press(m, ["enter", "q"])
  assert m.quit
  use _ <- promise.map(sleep(300))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

// --- the ways out ---------------------------------------------------------------------

fn pending_kinds(key: String) -> List(String) {
  events_of(lines_of(coachd.pending_path()), key) |> list.map(fn(e) { e.kind })
}

pub fn esc_on_a_step_asks_then_keeps_going_or_ends_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150") |> start("binary-search")
  let key = int.to_string(session(m).started)
  // esc asks; esc again keeps going.
  let m = press(m, ["esc"])
  assert app.context(m) == keymap.ConceptLeave
  let m = press(m, ["esc"])
  assert app.context(m) == keymap.DrillStep(revealed: False)
  // Nothing rated yet: ↵ only leaves, and the session waits.
  let m = press(m, ["esc", "enter"])
  assert m.screen == screen.Study
  assert session(m).ended == None
  let m = press(m, ["ctrl+a", "6"])
  assert app.context(m) == keymap.DrillStep(revealed: False)
  // One question rated: esc ↵ ends it and saves, as finishing does.
  let m = ran(m, True) |> press(["n", "6"]) |> ran(False) |> press(["esc"])
  assert app.context(m) == keymap.ConceptLeave
  let m = press(m, ["enter"])
  assert app.context(m) == keymap.DrillDone
  let assert Some(ended) = session(m).ended
  assert ended.rating == fsrs.Good && ended.mean == 0.6
  let assert Some(card) = concept.card_for(m.guest.concepts, "binary-search")
  assert card.last_rating == Some(fsrs.Good)
  // The open question with a run was left unrated: no question_finished.
  assert pending_kinds(key)
    == [
      "session_started", "question_started", "ran", "question_finished",
      "question_started", "ran", "session_ended",
    ]
}

pub fn esc_on_the_rating_screen_logs_it_unrated_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150") |> start("binary-search")
  let key = int.to_string(session(m).started)
  let m = ran(m, False) |> press(["n"])
  assert app.context(m) == keymap.ConceptRate
  let m = press(m, ["esc"])
  assert app.context(m) == keymap.DrillStep(revealed: False)
  let assert [first] = session(m).played
  assert first.rating == None
  let assert Ok(done) =
    events_of(lines_of(coachd.pending_path()), key)
    |> list.find(fn(e) { e.kind == "question_finished" })
  assert has(done, "\"rating\":null") && has(done, "\"skipped\":false")
  assert has(done, "\"runs_total\":1")
}

pub fn the_prefix_then_d_quits_from_the_editor_s_pane_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150") |> start("binary-search")
  let key = int.to_string(session(m).started)
  let m = ran(m, True) |> press(["n", "9"])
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
            id: 987_654,
            dir:,
            file: dir <> "/solution.ts",
            name: "nvim",
            live: "",
          )),
        )
      }),
    )
  assert app.context(m) == keymap.DrillTerminal
  // A key that is the editor's is the editor's: q types.
  let m = press(m, ["q"])
  assert !m.quit
  let m = press(m, ["ctrl+a", "d"])
  assert m.quit
  // The editor's folder went with it, and the session was ended and saved.
  assert !sys.exists(dir)
  let assert Some(card) = concept.card_for(m.guest.concepts, "binary-search")
  assert card.last_rating == Some(fsrs.Easy)
  assert list.last(pending_kinds(key)) == Ok("session_ended")
}

pub fn q_quits_on_the_study_window_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150")
  assert app.context(m) == keymap.StudyList
  assert press(m, ["q"]).quit
  assert press(m, ["ctrl+a", "d"]).quit
}
