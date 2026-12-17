//// The daemon against real files: a hive on a temporary folder, driven line
//// by line as stdin would drive it, its output collected from `emit`.

import coachd/daemon.{type Daemon}
import coachd/memory
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/string
import simplifile
import waggle
import waggle/hive

const concept = "binary-search"

fn temp_root(name: String) -> String {
  "build/test-tmp/" <> name <> "-" <> int.to_string(unique())
}

fn start(root: String) -> #(Daemon, Subject(String)) {
  let out = process.new_subject()
  let assert Ok(d) =
    daemon.start(daemon.config_in(root), fn(line) { process.send(out, line) })
  #(d, out)
}

fn feed(d: Daemon, lines: List(String)) -> Daemon {
  list.fold(lines, d, fn(d, line) {
    let #(d, go_on) = daemon.handle_line(d, line)
    assert go_on
    d
  })
}

/// Every line emitted until nothing more comes for a moment.
fn drain(out: Subject(String)) -> List(String) {
  case process.receive(out, 300) {
    Ok(line) -> [line, ..drain(out)]
    Error(Nil) -> []
  }
}

fn event(n: Int, rest: String) -> String {
  "{\"id\":\"s1-"
  <> int.to_string(n)
  <> "\",\"concept\":\""
  <> concept
  <> "\",\"session\":\"s1\",\"at\":"
  <> int.to_string(1_700_000_000_000 + n)
  <> ","
  <> rest
  <> "}"
}

fn append(n: Int, rest: String) -> String {
  "{\"op\":\"append\",\"event\":" <> event(n, rest) <> "}"
}

fn finished(n: Int, stem: String) -> String {
  append(
    n,
    "\"type\":\"question_finished\",\"stem\":\""
      <> stem
      <> "\",\"rating\":8,\"runs_to_pass\":1,\"runs_total\":1,\"asked_hints\":0,\"auto_hints\":0,\"seconds\":20,\"skipped\":false",
  )
}

fn session() -> List(String) {
  [
    append(1, "\"type\":\"session_started\",\"r\":1"),
    append(2, "\"type\":\"question_started\",\"stem\":\"cbs01\",\"help\":10"),
    append(
      3,
      "\"type\":\"ran\",\"stem\":\"cbs01\",\"passed\":true,\"failing\":0,\"followup\":null",
    ),
    finished(4, "cbs01"),
    finished(5, "cbs02"),
    finished(6, "cbs03"),
  ]
}

const worked_state =
  "{\"score\":0.77,\"help\":4,\"questions\":3,\"last_e\":0.88,\"sessions\":1,\"in_session\":true,\"session_score_start\":0.0,\"recent\":[{\"stem\":\"cbs03\",\"rating\":8,\"e\":0.88,\"runs_to_pass\":1,\"asked_hints\":0,\"followups\":[],\"skipped\":false},{\"stem\":\"cbs02\",\"rating\":8,\"e\":0.88,\"runs_to_pass\":1,\"asked_hints\":0,\"followups\":[],\"skipped\":false},{\"stem\":\"cbs01\",\"rating\":8,\"e\":0.88,\"runs_to_pass\":1,\"asked_hints\":0,\"followups\":[],\"skipped\":false}]}"

fn get(d: Daemon, out: Subject(String), req: String) -> String {
  let d =
    feed(d, [
      "{\"op\":\"get\",\"req\":\""
      <> req
      <> "\",\"concept\":\""
      <> concept
      <> "\"}",
    ])
  let _ = d
  let assert Ok(line) = process.receive(out, 2000)
  line
}

fn state_reply(req: String, state: String) -> String {
  "{\"type\":\"state\",\"concept\":\""
  <> concept
  <> "\",\"req\":\""
  <> req
  <> "\",\"state\":"
  <> state
  <> "}"
}

pub fn state_lines_after_every_applied_event_test() {
  let root = temp_root("lines")
  let #(d, out) = start(root)
  let d = feed(d, session())
  let lines = drain(out)
  // One unprompted line per event that changed the state: session_started
  // and the three finished questions. question_started and ran change
  // nothing a state line shows, but they are new ids, so they count too.
  assert list.length(lines) == 6
  assert list.all(lines, string.contains(_, "\"req\":null"))
  let assert Ok(last) = list.last(lines)
  assert last
    == "{\"type\":\"state\",\"concept\":\""
    <> concept
    <> "\",\"req\":null,\"state\":"
    <> worked_state
    <> "}"

  // A repeated id and an unknown event are not applied: no line.
  let d =
    feed(d, [
      finished(6, "cbs03"),
      append(7, "\"type\":\"from_the_future\",\"stem\":\"x\""),
    ])
  assert drain(out) == []
  assert get(d, out, "r1") == state_reply("r1", worked_state)

  // The memory page followed along.
  let assert Ok(page) = simplifile.read(memory.path(root <> "/memory", concept))
  assert string.contains(
    page,
    "Score **77%** · help **4** · 1 session · 3 questions",
  )
  assert string.ends_with(page, "## My notes\n")
}

pub fn killed_run_comes_back_with_the_same_state_test() {
  let root = temp_root("kill")
  let #(d, out) = start(root)
  let d = feed(d, session())
  let _ = drain(out)
  let before = get(d, out, "r1")

  let assert Ok(run) = hive.wake(daemon.coach(d), concept)
  let pid = waggle.pid(run)
  process.kill(pid)
  process.sleep(50)
  assert get(d, out, "r1") == before
  let assert Ok(again) = hive.wake(daemon.coach(d), concept)
  assert waggle.pid(again) != pid

  // The scribe follows the new run: the next event still gets its line.
  let d =
    feed(d, [
      append(
        8,
        "\"type\":\"session_ended\",\"fsrs_rating\":3,\"due_at\":1700000100000",
      ),
    ])
  let assert [line] = drain(out)
  assert string.contains(line, "\"in_session\":false")
  let _ = d
}

pub fn a_new_daemon_replays_the_log_test() {
  let root = temp_root("replay")
  let #(d, out) = start(root)
  let d = feed(d, session())
  let _ = drain(out)
  let before = get(d, out, "r1")
  let _ = daemon.handle_line(d, "{\"op\":\"quit\"}")

  // A second hive on the same folder: the program started again.
  let #(d2, out2) = start(root)
  assert get(d2, out2, "r1") == before
}

pub fn quit_reports_done_test() {
  let #(d, _out) = start(temp_root("quit"))
  let #(_, go_on) = daemon.handle_line(d, "{\"op\":\"quit\"}")
  assert !go_on
}

pub fn pending_events_are_appended_on_start_test() {
  let root = temp_root("pending")
  let #(d, out) = start(root)
  let d = feed(d, list.take(session(), 4))
  let _ = drain(out)
  let _ = d

  // The daemon was off; the TUI kept two events, one a repeat.
  let assert Ok(Nil) = simplifile.create_directory_all(root <> "/coachd")
  let pending = root <> "/coachd/pending.jsonl"
  let events = [
    event(
      4,
      "\"type\":\"question_finished\",\"stem\":\"cbs01\",\"rating\":8,\"runs_to_pass\":1",
    ),
    event(
      5,
      "\"type\":\"question_finished\",\"stem\":\"cbs02\",\"rating\":8,\"runs_to_pass\":1",
    ),
    event(
      6,
      "\"type\":\"question_finished\",\"stem\":\"cbs03\",\"rating\":8,\"runs_to_pass\":1",
    ),
    "not an event",
  ]
  let assert Ok(Nil) =
    simplifile.write(pending, string.join(events, "\n") <> "\n")

  let #(d2, out2) = start(root)
  let d2 = daemon.replay_pending(d2)
  // cbs01 was already in the log, so two questions are new.
  let lines = drain(out2)
  assert list.length(lines) == 2
  assert simplifile.read(pending) == Ok("")
  assert get(d2, out2, "r2") == state_reply("r2", worked_state)

  // Replaying again (the TUI wrote the same lines twice) changes nothing.
  let assert Ok(Nil) = simplifile.write(pending, string.join(events, "\n"))
  let d2 = daemon.replay_pending(d2)
  assert get(d2, out2, "r3") == state_reply("r3", worked_state)
}

pub fn bad_lines_get_error_lines_test() {
  let #(d, out) = start(temp_root("errors"))
  let d =
    feed(d, [
      "{nope",
      "{\"op\":\"get\",\"req\":\"r5\"}",
      "",
      "{\"op\":\"offer_followup\",\"req\":\"r6\",\"eligible\":[\"a\",\"b\"]}",
    ])
  let _ = d
  assert drain(out)
    == [
      "{\"type\":\"error\",\"req\":null,\"message\":\"not a valid op: {nope\"}",
      "{\"type\":\"error\",\"req\":\"r5\",\"message\":\"get: needs a string \\\"concept\\\"\"}",
      "{\"type\":\"followup\",\"req\":\"r6\",\"pick\":\"a\",\"ask\":null,\"source\":\"default\"}",
    ]
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int
