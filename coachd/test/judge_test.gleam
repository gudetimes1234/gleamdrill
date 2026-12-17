import coachd/followup.{Eligible, Request, Variant}
import coachd/judge.{Verdict}
import gleam/option.{None, Some}
import gleam/string

fn request() -> followup.Request {
  Request(
    req: Some("r13"),
    concept: "binary-search",
    stem: "cbs05_finish_min_rotated",
    eligible: [
      Eligible("log-n", "faster", "Can you do it in O(log n)?"),
      Eligible("rec", "recursion", ""),
    ],
    code: "function min(a) {\n  return Math.min(...a)\n}",
    variants: [Variant("linear", "O(n)"), Variant("halves", "O(log n)")],
    help: 6,
    score: 0.52,
  )
}

pub fn from_env_test() {
  assert judge.from_env(Error(Nil), Error(Nil)) == judge.Claude
  assert judge.from_env(Ok("1"), Ok("")) == judge.Claude
  assert judge.from_env(Error(Nil), Ok("./fake.sh")) == judge.Shell("./fake.sh")
  assert judge.from_env(Ok("0"), Ok("./fake.sh")) == judge.Off
  assert judge.from_env(Ok("off"), Error(Nil)) == judge.Off
  assert judge.from_env(Ok("false"), Error(Nil)) == judge.Off
  assert judge.timeout_from_env(Error(Nil)) == 15_000
  assert judge.timeout_from_env(Ok("300")) == 300
  assert judge.timeout_from_env(Ok("soon")) == 15_000
}

pub fn claude_command_test() {
  let #(program, args) = judge.command_line(judge.Claude)
  assert program == "/bin/sh"
  let assert ["-c", "exec 0<turn.txt\nexec \"$@\"", "sh", "claude", ..rest] =
    args
  let assert [
    "-p",
    "--model",
    "sonnet",
    "--effort",
    "low",
    "--output-format",
    "json",
    "--tools",
    "",
    "--strict-mcp-config",
    "--setting-sources",
    "",
    "--no-session-persistence",
    "--disable-slash-commands",
    "--system-prompt",
    _prompt,
  ] = rest
  assert judge.command_line(judge.Shell("./fake.sh"))
    == #("/bin/sh", ["-c", "exec 0<turn.txt\n./fake.sh"])
}

pub fn turn_test() {
  let turn = judge.turn(request(), "# binary-search\n\nScore **12%**\n")
  assert string.contains(
    turn,
    "   1 | function min(a) {\n   2 |   return Math.min(...a)\n   3 | }",
  )
  assert string.contains(turn, "- halves: O(log n)")
  assert string.contains(
    turn,
    "- id \"log-n\", kind faster, authored ask: Can you do it in O(log n)?",
  )
  assert string.contains(turn, "- id \"rec\", kind recursion\n")
  assert string.contains(turn, "Understanding score: 52%. Help level: 6")
  assert string.contains(turn, "<<<\n# binary-search\n\nScore **12%**\n>>>")
  assert string.contains(judge.turn(request(), ""), "(no memory page yet)")
}

pub fn parse_envelope_with_fence_test() {
  // What `claude -p --output-format json` prints, the answer in a fence.
  let stdout =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"```json\\n{\\\"pick\\\": \\\"log-n\\\", \\\"approach\\\": \\\"linear scan, O(n)\\\", \\\"already_optimal\\\": false, \\\"ask\\\": \\\"Can you beat linear time here?\\\", \\\"note\\\": \\\"Reached for a scan first.\\\"}\\n```\"}"
  assert judge.parse(stdout)
    == Ok(Verdict(
      pick: Some("log-n"),
      approach: "linear scan, O(n)",
      already_optimal: False,
      ask: Some("Can you beat linear time here?"),
      note: "Reached for a scan first.",
    ))
}

pub fn parse_bare_and_null_test() {
  let assert Ok(v) =
    judge.parse(
      "{\"pick\": null, \"approach\": \"halving, O(log n)\", \"already_optimal\": true, \"ask\": \"ignored\", \"note\": \"Already optimal.\"}",
    )
  assert v.pick == None
  // An ask without a pick means nothing.
  assert v.ask == None
  assert v.already_optimal
  // An empty ask is no ask.
  let assert Ok(v) = judge.parse("{\"pick\": \"rec\", \"ask\": \"\"}")
  assert v.ask == None
}

pub fn parse_garbage_test() {
  let assert Error(_) = judge.parse("")
  let assert Error(_) = judge.parse("I'd go with log-n.")
  let assert Error(_) = judge.parse("{\"choice\": \"log-n\"}")
  let assert Error(_) =
    judge.parse(
      "{\"type\":\"result\",\"is_error\":true,\"result\":\"overloaded\"}",
    )
}

pub fn check_test() {
  let ok = Verdict(Some("log-n"), "", False, Some("Faster?"), "")
  assert judge.check(request(), ok) == Ok(ok)
  let none = Verdict(None, "", True, None, "n")
  assert judge.check(request(), none) == Ok(none)
  let assert Error(_) =
    judge.check(request(), Verdict(..ok, pick: Some("bogus")))
  let assert Error(_) =
    judge.check(request(), Verdict(..ok, ask: Some(string.repeat("a", 201))))
}

pub fn events_and_replies_test() {
  let said =
    judge.said_event(
      request(),
      Verdict(Some("log-n"), "scan", False, Some("Faster?"), "note"),
      1_700_000_000_000,
    )
  assert said
    == "{\"id\":\"judge-r13-1700000000000\",\"concept\":\"binary-search\",\"session\":\"coachd\",\"at\":1700000000000,\"type\":\"judge_said\",\"stem\":\"cbs05_finish_min_rotated\",\"req\":\"r13\",\"approach\":\"scan\",\"note\":\"note\",\"pick\":\"log-n\",\"ask\":\"Faster?\"}"
  assert judge.reply_of(said)
    == Ok(#(
      "judge-r13-1700000000000",
      followup.Reply(
        Some("r13"),
        Some("log-n"),
        Some("Faster?"),
        followup.Judge,
      ),
    ))
  let failed = judge.failed_event(request(), "timed out", 5)
  assert string.contains(failed, "\"type\":\"judge_failed\"")
  assert string.contains(failed, "\"why\":\"timed out\"")
  // The default: the first eligible id.
  assert judge.reply_of(failed)
    == Ok(#(
      "judge-r13-5",
      followup.Reply(Some("r13"), Some("log-n"), None, followup.Default),
    ))
  // A judge_said from before replies came from the log, and other events,
  // stand for no reply.
  assert judge.reply_of(
      "{\"id\":\"j\",\"type\":\"judge_said\",\"stem\":\"s\",\"note\":\"n\"}",
    )
    == Error(Nil)
  assert judge.reply_of("{\"id\":\"x\",\"type\":\"ran\",\"pick\":null}")
    == Error(Nil)
}
