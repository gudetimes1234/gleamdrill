//// The live coach through the daemon (protocol v1.3), with fake coaches: a
//// shell script run as `GLEAMDRILL_COACH_CMD` would be, speaking stream-json.
//// Turns and replies make the round trip, the question's log replays the
//// transcript, quit kills the coach and everything under it, a coach that
//// crashes is reported, one live coach per question, the time limit.

import coachd/coach
import coachd/daemon.{type Daemon}
import coachd/transcript
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import simplifile
import waggle/disk
import waggle/hive

const question = "binary-search/cbs01/17"

type Fake {
  Fake(d: Daemon, out: Subject(String), root: String)
}

/// A daemon whose coach is `script`, run by `/bin/sh` in the coach's folder;
/// `$ROOT` in it is the test's folder, absolute.
fn fake(name: String, script: String, timeout_ms: Int) -> Fake {
  let root =
    "build/test-tmp/coach-"
    <> name
    <> "-"
    <> int.to_string(system_time())
    <> "-"
    <> int.to_string(unique())
  let assert Ok(cwd) = simplifile.current_directory()
  let abs = cwd <> "/" <> root
  let assert Ok(Nil) = simplifile.create_directory_all(abs)
  let assert Ok(Nil) = simplifile.write(abs <> "/coach.sh", script)
  let config =
    daemon.Config(
      ..daemon.config_in(abs),
      coach: coach.Shell("env ROOT='" <> abs <> "' sh '" <> abs <> "/coach.sh'"),
      coach_timeout_ms: timeout_ms,
      tmp_dir: abs,
    )
  let out = process.new_subject()
  let assert Ok(d) = daemon.start(config, fn(line) { process.send(out, line) })
  Fake(d:, out:, root: abs)
}

/// Answers every turn with a hint naming the turn's number, after a bit of
/// assistant text; keeps what it is told, its pid and its prompt.
const echo_coach =
  "echo $$ > \"$ROOT/coach.pid\"
cp system.txt \"$ROOT/system-seen.txt\"
n=0
while IFS= read -r line; do
  n=$((n+1))
  printf '%s\\n' \"$line\" >> \"$ROOT/told\"
  echo '{\"type\":\"system\",\"subtype\":\"init\"}'
  echo '{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"x\"}]}}'
  echo '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":'$n',\\\"text\\\":\\\"turn '$n'\\\"}\"}'
done
"

fn open(req: String) -> String {
  "{\"op\":\"coach_open\",\"req\":\""
  <> req
  <> "\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"session\":\"17\",\"system\":\"You are a coach.\"}"
}

fn turn(req: String, text: String) -> String {
  "{\"op\":\"coach_turn\",\"req\":\""
  <> req
  <> "\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"text\":\""
  <> text
  <> "\",\"reason\":\"asked\"}"
}

fn feed(d: Daemon, lines: List(String)) -> Daemon {
  list.fold(lines, d, fn(d, line) {
    let #(d, go_on) = daemon.handle_line(d, line)
    assert go_on
    d
  })
}

/// The question's events, read from its log.
fn logged(f: Fake) -> List(String) {
  disk.logs(f.root <> "/coachd/coach")(question).read()
}

fn kinds(f: Fake) -> List(String) {
  transcript.from_events(question, logged(f))
  |> transcript.entries
  |> list.map(fn(entry) {
    case entry {
      transcript.Opened(..) -> "opened"
      transcript.Turned(..) -> "turn"
      transcript.Replied(..) -> "reply"
      transcript.Closed(error: True, ..) -> "crashed"
      transcript.Closed(..) -> "closed"
    }
  })
}

fn pid_of(f: Fake) -> String {
  let assert True =
    until(now_ms() + 5000, fn() {
      simplifile.is_file(f.root <> "/coach.pid") == Ok(True)
    })
  let assert Ok(pid) = simplifile.read(f.root <> "/coach.pid")
  string.trim(pid)
}

/// Whether the process runs: there, and not a zombie waiting to be reaped.
fn alive(pid: String) -> Bool {
  case run_command("/bin/sh", ["-c", "ps -o stat= -p " <> pid], ".", 2000) {
    Ok(#(0, stat)) -> !string.starts_with(string.trim(stat), "Z")
    _ -> False
  }
}

fn coach_folders(root: String) -> List(String) {
  case simplifile.read_directory(root) {
    Ok(names) -> list.filter(names, string.starts_with(_, "coachd-coach-"))
    Error(_) -> []
  }
}

pub fn turns_and_replies_make_the_round_trip_test() {
  let f = fake("round-trip", echo_coach, 60_000)
  let d = feed(f.d, [open("c1"), turn("c1", "EVENT: one"), turn("c1", "two")])
  assert wait_for(f.out, "\"coach_status\"")
    == "{\"type\":\"coach_status\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"status\":\"open\",\"message\":\"\"}"
  assert wait_for(f.out, "\"coach_reply\"")
    == "{\"type\":\"coach_reply\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"text\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":1,\\\"text\\\":\\\"turn 1\\\"}\",\"error\":false,\"line\":1}"
  assert string.contains(wait_for(f.out, "\"coach_reply\""), "turn 2")
  // The coach was told each turn as a stream-json user line, and given the
  // TUI's prompt.
  let assert Ok(told) = simplifile.read(f.root <> "/told")
  assert told
    == "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"EVENT: one\"}}\n{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"two\"}}\n"
  assert simplifile.read(f.root <> "/system-seen.txt") == Ok("You are a coach.")
  let pid = pid_of(f)
  let _ =
    feed(d, [
      "{\"op\":\"coach_close\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\"}",
    ])
  assert string.contains(wait_for(f.out, "\"coach_status\""), "\"closed\"")
  assert until(now_ms() + 2000, fn() { !alive(pid) })
  // Both turns went before the first reply came.
  assert until(now_ms() + 2000, fn() {
    kinds(f) == ["opened", "turn", "turn", "reply", "reply", "closed"]
  })
  assert coach_folders(f.root) == []
}

pub fn the_log_replays_the_transcript_test() {
  let f = fake("replay", echo_coach, 60_000)
  let d = feed(f.d, [open("c1"), turn("c1", "first")])
  let _ = wait_for(f.out, "\"coach_reply\"")
  let _ = feed(d, [turn("c1", "second")])
  let _ = wait_for(f.out, "\"coach_reply\"")
  let entries =
    transcript.from_events(question, logged(f)) |> transcript.entries
  let assert [
    transcript.Opened(req: "c1", command: "shell", ..),
    transcript.Turned(req: "c1", reason: "asked", text: "first", ..),
    transcript.Replied(req: "c1", line: Some(1), error: False, text: one, ..),
    transcript.Turned(text: "second", ..),
    transcript.Replied(line: Some(2), ..),
  ] = entries
  assert string.contains(one, "turn 1")
  // A second daemon on the same folder: the question's run replays its log
  // to the same transcript.
  let out = process.new_subject()
  let assert Ok(again) =
    daemon.start(daemon.config_in(f.root), fn(line) { process.send(out, line) })
  let assert Ok(replayed) = hive.get(daemon.coaches(again), question)
  assert transcript.entries(replayed) == entries
  assert string.contains(
    transcript.render(replayed),
    "turn c1 (asked)\n    first",
  )
  // `coachd transcript` lists the question and prints it.
  let dir = f.root <> "/coachd/coach"
  assert transcript.run(["--coach-dir", dir], "unused") == Ok(question)
  let assert Ok(text) = transcript.run([question], dir)
  assert string.starts_with(
    text,
    "# " <> question <> "\n\n+0.0s opened c1 (shell)",
  )
  assert string.contains(text, "reply c1 in ")
  let assert Error(_) = transcript.run(["binary-search/none/1"], dir)
}

pub fn quit_kills_the_coach_and_everything_under_it_test() {
  let marker = "32." <> int.to_string(system_time() % 1_000_000_000)
  let f =
    fake(
      "quit",
      "sh -c 'sleep " <> marker <> "1 & wait' &\n" <> echo_coach,
      60_000,
    )
  let d = feed(f.d, [open("c1")])
  let pid = pid_of(f)
  assert until(now_ms() + 5000, fn() { running(marker) })
  assert coach_folders(f.root) != []
  let #(_, go_on) = daemon.handle_line(d, "{\"op\":\"quit\"}")
  assert !go_on
  assert until(now_ms() + 2000, fn() { !running(marker) && !alive(pid) })
  assert coach_folders(f.root) == []
  // Cancelled work logs nothing more.
  assert kinds(f) == ["opened"]
}

pub fn quit_right_after_close_lets_the_coach_close_test() {
  let f = fake("close-quit", echo_coach, 60_000)
  let d = feed(f.d, [open("c1")])
  let pid = pid_of(f)
  let d =
    feed(d, [
      "{\"op\":\"coach_close\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\"}",
    ])
  let #(_, go_on) = daemon.handle_line(d, "{\"op\":\"quit\"}")
  assert !go_on
  // By the time quit returns, the close is done and logged.
  assert kinds(f) == ["opened", "closed"]
  assert until(now_ms() + 2000, fn() { !alive(pid) })
}

pub fn a_crashed_coach_is_reported_test() {
  let f = fake("crash", "read -r line\necho 'oops' >&2\nexit 3\n", 60_000)
  let d = feed(f.d, [open("c1"), turn("c1", "hello")])
  let _ = wait_for(f.out, "\"open\"")
  assert wait_for(f.out, "\"coach_status\"")
    == "{\"type\":\"coach_status\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"status\":\"error\",\"message\":\"the coach exited with 3\"}"
  assert until(now_ms() + 2000, fn() {
    kinds(f) == ["opened", "turn", "crashed"]
  })
  // A turn for it now: no coach is open.
  let _ = feed(d, [turn("c1", "again")])
  assert string.contains(
    wait_for(f.out, "\"coach_status\""),
    "\"status\":\"error\",\"message\":\"no coach is open for binary-search/cbs01\"",
  )
  // A command that can't run at all is reported the same way.
  let g = fake("no-command", "exec /no/such/coach\n", 60_000)
  let _ = feed(g.d, [open("c2")])
  let _ = wait_for(g.out, "\"open\"")
  assert string.contains(
    wait_for(g.out, "\"coach_status\""),
    "\"status\":\"error\",\"message\":\"the coach exited with 127\"",
  )
}

pub fn one_live_coach_per_question_test() {
  let f = fake("reopen", echo_coach, 60_000)
  let d = feed(f.d, [open("c1")])
  let first = pid_of(f)
  let _ = wait_for(f.out, "\"open\"")
  let assert Ok(Nil) = simplifile.delete(f.root <> "/coach.pid")
  // Opened again (the TUI restarted it): the first is closed.
  let d = feed(d, [open("c2")])
  assert until(now_ms() + 2000, fn() { !alive(first) })
  let second = pid_of(f)
  assert alive(second)
  let _ = feed(d, [turn("c2", "hi")])
  let reply = wait_for(f.out, "\"coach_reply\"")
  assert string.contains(reply, "\"req\":\"c2\"")
  // A turn for the closed one gets an error, and isn't told to anyone.
  let _ = feed(d, [turn("c1", "old")])
  assert string.contains(wait_for(f.out, "\"coach_status\""), "\"req\":\"c1\"")
}

pub fn a_coach_past_its_time_is_killed_test() {
  let f = fake("timeout", echo_coach, 400)
  let _ = feed(f.d, [open("c1")])
  let pid = pid_of(f)
  let _ = wait_for(f.out, "\"open\"")
  assert wait_for(f.out, "\"coach_status\"")
    == "{\"type\":\"coach_status\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"status\":\"closed\",\"message\":\"timed out after 400 ms\"}"
  assert until(now_ms() + 2000, fn() { !alive(pid) })
  assert until(now_ms() + 2000, fn() { kinds(f) == ["opened", "closed"] })
  assert coach_folders(f.root) == []
}

pub fn the_coach_off_test() {
  let root = "build/test-tmp/coach-off-" <> int.to_string(system_time())
  let out = process.new_subject()
  let assert Ok(d) =
    daemon.start(daemon.config_in(root), fn(line) { process.send(out, line) })
  assert daemon.capabilities(d) == ["history"]
  let _ = feed(d, [open("c1")])
  assert process.receive(out, 1000)
    == Ok(
      "{\"type\":\"coach_status\",\"req\":\"c1\",\"concept\":\"binary-search\",\"stem\":\"cbs01\",\"status\":\"error\",\"message\":\"the coach is off in coachd\"}",
    )
  let f = fake("on", echo_coach, 1000)
  assert daemon.capabilities(f.d) == ["history", "coach"]
}

// ---------------------------------------------------------------- helpers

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

fn running(marker: String) -> Bool {
  case
    run_command("/bin/sh", ["-c", "pgrep -f '" <> marker <> "'"], ".", 2000)
  {
    Ok(#(0, _)) -> True
    _ -> False
  }
}

fn now_ms() -> Int {
  system_time() / 1_000_000
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int

@external(erlang, "os", "system_time")
fn system_time() -> Int

@external(erlang, "coachd_ffi", "run_command")
fn run_command(
  program: String,
  args: List(String),
  cwd: String,
  timeout_ms: Int,
) -> Result(#(Int, String), String)
