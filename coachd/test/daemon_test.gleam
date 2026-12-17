//// The daemon against real files: a hive on a temporary folder, driven line
//// by line as stdin would drive it, its output collected from `emit`.
////
//// No fixed waits: `settle` uses `daemon.flush` as a barrier (every line owed
//// is written when it returns), then reads what is there with a deadline.

import coachd/daemon.{type Daemon}
import coachd/index
import coachd/judge
import coachd/memory
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import simplifile
import waggle
import waggle/disk
import waggle/hive

const concept = "binary-search"

/// A folder no earlier run has used. (`unique()` starts again in every VM,
/// so it needs the clock beside it.)
fn temp_root(name: String) -> String {
  let root =
    "build/test-tmp/"
    <> name
    <> "-"
    <> int.to_string(system_time())
    <> "-"
    <> int.to_string(unique())
  let _ = simplifile.delete_all([root])
  root
}

fn start(root: String) -> #(Daemon, Subject(String)) {
  start_with(daemon.config_in(root))
}

/// The daemon and the lines it writes.
pub fn start_with(config: daemon.Config) -> #(Daemon, Subject(String)) {
  let out = process.new_subject()
  let assert Ok(d) = daemon.start(config, fn(line) { process.send(out, line) })
  #(d, out)
}

fn feed(d: Daemon, lines: List(String)) -> Daemon {
  list.fold(lines, d, fn(d, line) {
    let #(d, go_on) = daemon.handle_line(d, line)
    assert go_on
    d
  })
}

/// Every line the daemon owes so far, in order.
fn settle(d: Daemon, out: Subject(String)) -> List(String) {
  daemon.flush(d)
  take(out, [])
}

fn take(out: Subject(String), acc: List(String)) -> List(String) {
  case process.receive(out, 0) {
    Ok(line) -> take(out, [line, ..acc])
    Error(Nil) -> list.reverse(acc)
  }
}

/// Wait up to 5 s for the line containing `needle`; lines before it are
/// dropped.
fn wait_for(out: Subject(String), needle: String) -> String {
  wait_until(out, needle, now_ms() + 5000)
}

fn wait_until(out: Subject(String), needle: String, deadline: Int) -> String {
  let left = int.max(deadline - now_ms(), 0)
  let assert Ok(line) = process.receive(out, left)
  case string.contains(line, needle) {
    True -> line
    False -> wait_until(out, needle, deadline)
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

/// The reply to a `get`. Lines owed before it are settled first.
fn get(d: Daemon, out: Subject(String), req: String) -> String {
  let _ = settle(d, out)
  let _ =
    feed(d, [
      "{\"op\":\"get\",\"req\":\""
      <> req
      <> "\",\"concept\":\""
      <> concept
      <> "\"}",
    ])
  wait_for(out, "\"req\":\"" <> req <> "\"")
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

/// Kill the concept's current run and wait until it is down.
fn kill_run(d: Daemon) -> process.Pid {
  let assert Ok(run) = hive.wake(daemon.coach(d), concept)
  let pid = waggle.pid(run)
  let monitor = process.monitor(pid)
  process.kill(pid)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(5000)
  pid
}

pub fn state_lines_after_every_applied_event_test() {
  let root = temp_root("lines")
  let #(d, out) = start(root)
  let d = feed(d, session())
  let lines = settle(d, out)
  // One unprompted line per applied event: question_started and ran change
  // nothing a state line shows, but they are applied events too.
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
  assert settle(d, out) == []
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
  let _ = settle(d, out)
  let before = get(d, out, "r1")

  let pid = kill_run(d)
  assert get(d, out, "r2") == string.replace(before, "\"r1\"", "\"r2\"")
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
  let assert [line] = settle(d, out)
  assert string.contains(line, "\"in_session\":false")
}

/// A killer process kills the concept's run at random moments while events
/// are appended, so a kill can land between the wake and the append (the
/// append is then lost in the dying run), between the log write and the
/// apply (no step is ever sent), or after a new run started with no
/// subscriber yet. Every event must still land exactly once and get exactly
/// one state line, in order.
pub fn appends_survive_a_run_killed_at_any_moment_test() {
  let root = temp_root("stress")
  let #(d, out) = start(root)
  let d = feed(d, [append(1, "\"type\":\"session_started\",\"r\":1")])
  let assert [_] = settle(d, out)
  let coach = daemon.coach(d)
  let handshake = process.new_subject()
  process.spawn_unlinked(fn() {
    let stop = process.new_subject()
    process.send(handshake, stop)
    kill_loop(coach, stop, 0)
  })
  let assert Ok(stop) = process.receive(handshake, 1000)
  let kills = process.new_subject()
  let questions = 40
  let d =
    int.range(from: 2, to: questions + 2, with: d, run: fn(d, n) {
      feed(d, [finished(n, "q" <> int.to_string(n))])
    })
  process.send(stop, kills)
  let assert Ok(killed) = process.receive(kills, 5000)
  // It did kill runs mid-stream (otherwise this proves nothing).
  assert killed >= 5
  let lines = settle(d, out)
  let counts =
    list.map(lines, fn(line) {
      let assert Ok(#(_, rest)) = string.split_once(line, "\"questions\":")
      let assert Ok(#(n, _)) = string.split_once(rest, ",")
      let assert Ok(n) = int.parse(n)
      n
    })
  assert counts
    == int.range(from: questions, to: 0, with: [], run: list.prepend)
  assert string.contains(
    get(d, out, "end"),
    "\"questions\":" <> int.to_string(questions) <> ",",
  )
}

/// Kill the current run every 10 to 30 ms until told to stop, at most 30
/// times (the hive gives up after 100 restarts in 5 s, however slow the
/// disk); reply with the number of kills.
fn kill_loop(
  coach: daemon.Coach,
  stop: Subject(Subject(Int)),
  kills: Int,
) -> Nil {
  case process.receive(stop, 10 + int.random(20)) {
    Ok(reply) -> process.send(reply, kills)
    Error(Nil) if kills >= 30 -> kill_loop(coach, stop, kills)
    Error(Nil) ->
      case daemon.rescue(fn() { hive.wake(coach, concept) }) {
        Ok(Ok(run)) -> {
          process.kill(waggle.pid(run))
          kill_loop(coach, stop, kills + 1)
        }
        _ -> kill_loop(coach, stop, kills)
      }
  }
}

pub fn a_new_daemon_replays_the_log_test() {
  let root = temp_root("replay")
  let #(d, out) = start(root)
  let d = feed(d, session())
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
  assert list.length(settle(d, out)) == 4

  // The daemon was off; the TUI kept three events, one already in the log.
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
  assert list.length(settle(d2, out2)) == 2
  assert simplifile.read(pending) == Ok("")
  assert get(d2, out2, "r2") == state_reply("r2", worked_state)

  // Replaying again (the TUI wrote the same lines twice) changes nothing.
  let assert Ok(Nil) = simplifile.write(pending, string.join(events, "\n"))
  let d2 = daemon.replay_pending(d2)
  assert settle(d2, out2) == []
  assert get(d2, out2, "r3") == state_reply("r3", worked_state)
}

pub fn history_has_a_point_per_rated_question_test() {
  let root = temp_root("history")
  let #(d, out) = start(root)
  let d =
    feed(d, [
      "{\"op\":\"history\",\"req\":\"h0\",\"concept\":\"" <> concept <> "\"}",
    ])
  assert wait_for(out, "\"h0\"")
    == "{\"type\":\"history\",\"req\":\"h0\",\"concept\":\"binary-search\",\"points\":[]}"
  let d =
    feed(
      d,
      list.append(session(), [
        // A repeated id, an unknown event and a question skipped unrated add
        // no point.
        finished(6, "cbs03"),
        append(7, "\"type\":\"from_the_future\""),
        append(
          8,
          "\"type\":\"question_finished\",\"stem\":\"cbs04\",\"rating\":null,\"skipped\":true",
        ),
      ]),
    )
  let _ = settle(d, out)
  let _ =
    feed(d, [
      "{\"op\":\"history\",\"req\":\"h1\",\"concept\":\"" <> concept <> "\"}",
      "{\"op\":\"history\",\"req\":\"h2\"}",
    ])
  assert wait_for(out, "\"h1\"")
    == "{\"type\":\"history\",\"req\":\"h1\",\"concept\":\"binary-search\",\"points\":[{\"at\":1700000000004,\"score\":0.44,\"help\":8,\"questions\":1},{\"at\":1700000000005,\"score\":0.66,\"help\":6,\"questions\":2},{\"at\":1700000000006,\"score\":0.77,\"help\":4,\"questions\":3}]}"
  assert wait_for(out, "\"h2\"")
    == "{\"type\":\"error\",\"req\":\"h2\",\"message\":\"history: needs a string \\\"concept\\\"\"}"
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
  assert settle(d, out)
    == [
      "{\"type\":\"error\",\"req\":null,\"message\":\"not a valid op: {nope\"}",
      "{\"type\":\"error\",\"req\":\"r5\",\"message\":\"get: needs a string \\\"concept\\\"\"}",
      "{\"type\":\"followup\",\"req\":\"r6\",\"pick\":\"a\",\"ask\":null,\"source\":\"default\"}",
    ]
}

fn now_ms() -> Int {
  system_time() / 1_000_000
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int

@external(erlang, "os", "system_time")
fn system_time() -> Int

// ---------------------------------------------------------------- the judge

/// A daemon whose judge is a fake: `script` run by `/bin/sh -c` (as
/// GLEAMDRILL_JUDGE_CMD would be), in a temporary folder, with the turn on
/// stdin. `$ROOT` in the script is the test's folder, absolute.
fn judged(name: String, script: String, timeout_ms: Int) -> Judged {
  let root = temp_root(name)
  let assert Ok(cwd) = simplifile.current_directory()
  let abs = cwd <> "/" <> root
  let assert Ok(Nil) = simplifile.create_directory_all(abs)
  let config =
    daemon.Config(
      ..daemon.config_in(root),
      judge: judge.Shell("ROOT='" <> abs <> "'\n" <> script),
      judge_timeout_ms: timeout_ms,
      tmp_dir: abs,
    )
  let #(d, out) = start_with(config)
  Judged(d:, out:, root: abs)
}

type Judged {
  Judged(d: Daemon, out: Subject(String), root: String)
}

/// A judge that keeps its turn in $ROOT/turn-seen.txt and prints `reply`.
fn fake_reply(name: String, reply: String) -> Judged {
  let j =
    judged(name, "cat > \"$ROOT/turn-seen.txt\"\ncat \"$ROOT/reply.txt\"", 5000)
  let assert Ok(Nil) = simplifile.write(j.root <> "/reply.txt", reply)
  j
}

const offer =
  "{\"op\":\"offer_followup\",\"req\":\"r13\",\"concept\":\"binary-search\",\"stem\":\"cbs05_finish_min_rotated\",\"eligible\":[{\"id\":\"log-n\",\"kind\":\"faster\",\"ask\":\"Can you do it in O(log n)?\"},\"rec\"],\"code\":\"function min(a) {\\n  return Math.min(...a)\\n}\",\"variants\":[{\"label\":\"halves\",\"complexity\":\"O(log n)\"}],\"help\":6,\"score\":0.52}"

/// Send the offer and wait for its `followup` reply. The judge's event is in
/// the log by then: the reply is written from it.
fn ask_judge(j: Judged) -> String {
  let _ = feed(j.d, [offer])
  wait_for(j.out, "\"type\":\"followup\"")
}

/// The judge events in the concept's log, in order.
fn judge_events(j: Judged) -> List(String) {
  disk.logs(j.root <> "/coachd/runs")(concept).read()
  |> list.filter(string.contains(_, "\"session\":\"coachd\""))
}

fn envelope(answer: String) -> String {
  json.to_string(
    json.object([
      #("type", json.string("result")),
      #("is_error", json.bool(False)),
      #("result", json.string("```json\n" <> answer <> "\n```")),
    ]),
  )
}

pub fn judge_good_pick_test() {
  let j =
    fake_reply(
      "judge-pick",
      envelope(
        "{\"pick\": \"log-n\", \"approach\": \"linear scan, O(n)\", \"already_optimal\": false, \"ask\": \"Your scan works. Could you find it without looking at every element?\", \"note\": \"Went for a linear scan; didn't use the sorted halves.\"}",
      ),
    )
  // A memory page for the judge to read.
  let d = feed(j.d, session())
  let _ = settle(d, j.out)
  assert ask_judge(j)
    == "{\"type\":\"followup\",\"req\":\"r13\",\"pick\":\"log-n\",\"ask\":\"Your scan works. Could you find it without looking at every element?\",\"source\":\"judge\"}"

  // It saw the numbered code, the follow-ups and the memory page.
  let assert Ok(turn) = simplifile.read(j.root <> "/turn-seen.txt")
  assert string.contains(turn, "   2 |   return Math.min(...a)")
  assert string.contains(turn, "kind faster, authored ask: Can you do it")
  assert string.contains(turn, "Score **77%** · help **4**")

  // The answer is in the log as a judge_said event, and its note is on the
  // memory page.
  let assert [said] = judge_events(j)
  assert string.contains(said, "\"type\":\"judge_said\"")
  assert string.contains(said, "\"id\":\"judge-r13-")
  assert string.contains(said, "\"pick\":\"log-n\"")
  let _ = settle(d, j.out)
  let assert Ok(page) =
    simplifile.read(memory.path(j.root <> "/memory", concept))
  assert string.contains(
    page,
    "- **cbs05_finish_min_rotated** (linear scan, O(n)): Went for a linear scan; didn't use the sorted halves.",
  )
}

pub fn judge_null_pick_test() {
  let j =
    fake_reply(
      "judge-null",
      "{\"pick\": null, \"approach\": \"halving, O(log n)\", \"already_optimal\": true, \"ask\": \"\", \"note\": \"Already O(log n).\"}",
    )
  assert ask_judge(j)
    == "{\"type\":\"followup\",\"req\":\"r13\",\"pick\":null,\"ask\":null,\"source\":\"judge\"}"
  let assert [said] = judge_events(j)
  assert string.contains(said, "\"note\":\"Already O(log n).\"")
}

const default_reply =
  "{\"type\":\"followup\",\"req\":\"r13\",\"pick\":\"log-n\",\"ask\":null,\"source\":\"default\"}"

/// The judge failed: the default answered, from a judge_failed event (no
/// judge_said).
fn failed(j: Judged, why: String) -> Bool {
  case list.last(judge_events(j)) {
    Ok(event) ->
      string.contains(event, "\"type\":\"judge_failed\"")
      && string.contains(event, why)
    Error(Nil) -> False
  }
}

pub fn judge_pick_not_eligible_falls_back_test() {
  let j =
    fake_reply(
      "judge-bogus",
      envelope(
        "{\"pick\": \"tail-rec\", \"approach\": \"x\", \"already_optimal\": false, \"ask\": \"Now tail-recursive?\", \"note\": \"n\"}",
      ),
    )
  assert ask_judge(j) == default_reply
  assert failed(j, "rejected: pick tail-rec")
  // An ask over 200 characters falls back too.
  let assert Ok(Nil) =
    simplifile.write(
      j.root <> "/reply.txt",
      "{\"pick\": \"rec\", \"ask\": \""
        <> string.repeat("a", 201)
        <> "\", \"note\": \"n\"}",
    )
  assert ask_judge(j) == default_reply
  assert failed(j, "ask of 201 characters")
  assert !list.any(judge_events(j), string.contains(_, "judge_said"))
}

pub fn judge_garbage_falls_back_test() {
  let j = fake_reply("judge-garbage", "I would pick log-n, honestly.")
  assert ask_judge(j) == default_reply
  assert failed(j, "no JSON object")
  // A judge that fails outright.
  let j = judged("judge-exit", "echo '{\"pick\": \"log-n\"}'\nexit 3", 5000)
  assert ask_judge(j) == default_reply
  assert failed(j, "exited with status 3")
}

/// Processes whose command line holds `marker`.
fn running(marker: String) -> Bool {
  case
    run_command("/bin/sh", ["-c", "pgrep -f '" <> marker <> "'"], ".", 2000)
  {
    Ok(#(0, _)) -> True
    _ -> False
  }
}

fn judge_folders(root: String) -> List(String) {
  list.filter(folders(root), string.starts_with(_, "coachd-judge-"))
}

pub fn judge_hang_is_killed_test() {
  // A judge that never answers, with a child and a grandchild of its own:
  // killed at the limit, the default answers.
  let marker = "30." <> int.to_string(system_time() % 1_000_000_000)
  let j =
    judged(
      "judge-hang",
      "sh -c 'sleep " <> marker <> "1 & wait' &\nsleep " <> marker <> "2",
      300,
    )
  let started = now_ms()
  assert ask_judge(j) == default_reply
  let took = now_ms() - started
  assert took >= 300 && took < 3000
  assert failed(j, "timed out")
  // Nothing is left: no process under the judge, no folder.
  assert until(now_ms() + 2000, fn() { !running(marker) })
  assert judge_folders(j.root) == []
}

pub fn judge_off_answers_at_once_test() {
  let root = temp_root("judge-off")
  let #(d, out) = start_with(daemon.config_in(root))
  let _ = feed(d, [offer])
  // No process, no wait: the reply is written before handle_line returns.
  assert take(out, []) == [default_reply]
}

pub fn judge_not_asked_without_eligible_test() {
  // A judge that would answer, but there is nothing to pick from.
  let j = fake_reply("judge-empty", "{\"pick\": null, \"note\": \"n\"}")
  let _ =
    feed(j.d, ["{\"op\":\"offer_followup\",\"req\":\"r1\",\"eligible\":[]}"])
  assert take(j.out, [])
    == [
      "{\"type\":\"followup\",\"req\":\"r1\",\"pick\":null,\"ask\":null,\"source\":\"default\"}",
    ]
  assert simplifile.is_file(j.root <> "/turn-seen.txt") == Ok(False)
}

@external(erlang, "coachd_ffi", "run_command")
fn run_command(
  program: String,
  args: List(String),
  cwd: String,
  timeout_ms: Int,
) -> Result(#(Int, String), String)

pub fn quit_kills_a_running_judge_test() {
  // A judge that hangs in a child process of its own shell, which has a
  // child of its own.
  let marker = "31." <> int.to_string(system_time() % 1_000_000_000)
  let j =
    judged(
      "judge-quit",
      "sh -c 'sleep " <> marker <> "1 & wait' &\nwait",
      60_000,
    )
  let d = feed(j.d, [offer])
  // Wait (up to 5 s) until its sleep is running.
  assert until(now_ms() + 5000, fn() { running(marker) })
  assert judge_folders(j.root) != []

  let #(_, go_on) = daemon.handle_line(d, "{\"op\":\"quit\"}")
  assert !go_on
  // Gone: the sleep, the judge's folder; and no reply for the dropped offer,
  // nor anything in the log.
  assert until(now_ms() + 2000, fn() { !running(marker) })
  assert judge_folders(j.root) == []
  assert !list.any(take(j.out, []), string.contains(_, "\"type\":\"followup\""))
  assert judge_events(j) == []
}

pub fn judge_reply_survives_a_killed_run_test() {
  // The run is killed while the judge thinks: its answer goes to the run
  // that replaced it, and the reply is still written, once.
  let j =
    judged(
      "judge-kill",
      "sleep 0.3\necho '{\"pick\": \"rec\", \"ask\": \"Recursively?\", \"note\": \"n\"}'",
      5000,
    )
  let _ = feed(j.d, [offer])
  process.sleep(100)
  let _ = kill_run(j.d)
  assert wait_for(j.out, "\"type\":\"followup\"")
    == "{\"type\":\"followup\",\"req\":\"r13\",\"pick\":\"rec\",\"ask\":\"Recursively?\",\"source\":\"judge\"}"
  assert !list.any(settle(j.d, j.out), string.contains(_, "\"followup\""))
  let assert [_] = judge_events(j)
}

pub fn judge_gets_the_prompt_rules_test() {
  // A fake judge that keeps the system prompt it was given.
  let j =
    judged(
      "judge-prompt",
      "cp system.txt \"$ROOT/system-seen.txt\"\necho '{\"pick\": null, \"note\": \"n\"}'",
      5000,
    )
  let _ = ask_judge(j)
  let assert Ok(prompt) = simplifile.read(j.root <> "/system-seen.txt")
  // It may state the target, never the technique.
  assert string.contains(prompt, "You may state the target")
  assert string.contains(prompt, "\"in O(log n) time\"")
  assert string.contains(prompt, "Never name or hint at the technique")
  assert string.contains(prompt, "\"binary search\"")
  assert string.contains(prompt, "\"use the array's structure\"")
  assert string.contains(
    prompt,
    "Good: \"That works. Can you find the minimum in O(log n) time?\"",
  )
  assert string.contains(prompt, "(it hints at the method)")
}

fn folders(dir: String) -> List(String) {
  case simplifile.read_directory(dir) {
    Ok(names) -> names
    Error(_) -> []
  }
}

/// Poll `check` every 20 ms until it holds or the deadline passes.
fn until(deadline: Int, check: fn() -> Bool) -> Bool {
  case check() {
    True -> True
    False ->
      case now_ms() > deadline {
        True -> False
        False -> {
          process.sleep(20)
          until(deadline, check)
        }
      }
  }
}

// ---------------------------------------------------------------- index

fn other(concept: String, n: Int, rest: String) -> String {
  "{\"op\":\"append\",\"event\":{\"id\":\""
  <> concept
  <> "-"
  <> int.to_string(n)
  <> "\",\"concept\":\""
  <> concept
  <> "\",\"session\":\"s2\",\"at\":"
  <> int.to_string(1_765_900_000_000 + n)
  <> ","
  <> rest
  <> "}}"
}

fn read_index(root: String) -> String {
  let assert Ok(text) =
    simplifile.read(index.path(daemon.config_in(root).memory_dir))
  text
}

pub fn index_follows_every_concept_test() {
  let root = temp_root("index")
  let #(d, out) = start(root)
  let d =
    feed(
      d,
      list.append(session(), [
        append(
          7,
          "\"type\":\"session_ended\",\"fsrs_rating\":3,\"due_at\":1766000000000",
        ),
        other("graphs", 1, "\"type\":\"session_started\",\"r\":1"),
      ]),
    )
  let _ = settle(d, out)
  let text = read_index(root)
  let due = index.local_date(1_766_000_000_000)
  let practised = index.local_date(1_700_000_000_006)
  assert string.contains(
    text,
    "| binary-search | 77% | 4 | 3 | " <> practised <> " | " <> due <> " |\n",
  )
  assert string.contains(text, "| graphs | 0% | 10 | 0 | – | – |\n")
  // Next due first.
  let assert Ok(#(before_graphs, _)) = string.split_once(text, "| graphs")
  assert string.contains(before_graphs, "| binary-search")

  // Deleted: the next event that changes nothing in the index writes it
  // again all the same.
  let assert Ok(Nil) =
    simplifile.delete(index.path(daemon.config_in(root).memory_dir))
  let d = feed(d, [other("graphs", 2, "\"type\":\"hint\",\"stem\":\"g01\"")])
  let _ = settle(d, out)
  assert read_index(root) == text
}

pub fn index_is_built_from_every_log_at_start_test() {
  let root = temp_root("index-start")
  let config = daemon.config_in(root)
  let logs = disk.logs(config.runs_dir)
  // Logs written by an earlier daemon, before there was an index.
  list.each(session(), fn(line) {
    let assert Ok(ev) = string.split_once(line, "\"event\":")
    logs(concept).write(string.drop_end(ev.1, 1))
  })
  list.each(["trees", "at://did:plc:x/heaps"], fn(c) {
    logs(c).write(
      "{\"id\":\"x\",\"concept\":\""
      <> c
      <> "\",\"type\":\"session_ended\",\"due_at\":1766000000000}",
    )
  })
  let #(d, out) = start(root)
  // The scribe has built the index once it answers.
  let _ = settle(d, out)
  let text = read_index(root)
  let due = index.local_date(1_766_000_000_000)
  let lines =
    string.split(text, "\n")
    |> list.filter(string.starts_with(_, "| "))
    |> list.drop(1)
  assert lines
    == [
      "| at://did:plc:x/heaps | 0% | 10 | 0 | – | " <> due <> " |",
      "| trees | 0% | 10 | 0 | – | " <> due <> " |",
      "| binary-search | 77% | 4 | 3 | "
        <> index.local_date(1_700_000_000_006)
        <> " | – |",
    ]
  // No run was started to build it.
  assert hive.awake(daemon.coach(d)) == 0

  // A My notes section the person added survives the next rewrite.
  let file = index.path(config.memory_dir)
  let assert Ok(Nil) = simplifile.append(file, "## My notes\n\ntrees next\n")
  let d = feed(d, [other("trees", 1, "\"type\":\"session_started\",\"r\":1")])
  let _ = settle(d, out)
  let text = read_index(root)
  assert string.ends_with(text, "\n## My notes\n\ntrees next\n")
  assert string.contains(text, "| trees | 0% | 10 | 0 | – | " <> due <> " |")
}
