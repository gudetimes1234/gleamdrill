import coachd/coach
import coachd/followup
import coachd/protocol
import gleam/list
import gleam/option.{None, Some}
import gleam/string

pub fn parse_append_test() {
  let assert protocol.Append(concept: "binary-search", id: "s-1", event: text) =
    protocol.parse(
      "{\"op\":\"append\",\"event\":{\"id\":\"s-1\",\"concept\":\"binary-search\",\"type\":\"hint\",\"stem\":\"é\",\"asked\":true,\"x\":null}}",
    )
  // The event goes into the log as JSON text, unknown fields and all.
  assert string.contains(text, "\"stem\":\"é\"")
  assert string.contains(text, "\"x\":null")
}

pub fn parse_append_needs_id_and_concept_test() {
  let assert protocol.Invalid(req: None, ..) =
    protocol.parse("{\"op\":\"append\",\"event\":{\"concept\":\"c\"}}")
  let assert protocol.Invalid(..) =
    protocol.parse("{\"op\":\"append\",\"event\":{\"id\":\"1\"}}")
  let assert protocol.Invalid(..) = protocol.parse("{\"op\":\"append\"}")
  let assert protocol.Invalid(..) =
    protocol.parse(
      "{\"op\":\"append\",\"event\":{\"id\":\"\",\"concept\":\"c\"}}",
    )
}

pub fn parse_get_test() {
  assert protocol.parse("{\"op\":\"get\",\"req\":\"r12\",\"concept\":\"c\"}")
    == protocol.Get(req: Some("r12"), concept: "c")
  let assert protocol.Invalid(req: Some("r1"), ..) =
    protocol.parse("{\"op\":\"get\",\"req\":\"r1\"}")
}

pub fn parse_offer_followup_test() {
  let assert protocol.OfferFollowup(request) =
    protocol.parse(
      "{\"op\":\"offer_followup\",\"req\":\"r13\",\"concept\":\"bs\",\"stem\":\"cbs05\",\"eligible\":[\"log-n\",\"rec\"],\"code\":\"x\",\"variants\":[{\"label\":\"a\",\"complexity\":\"O(log n)\"}],\"help\":6,\"score\":1}",
    )
  assert followup.ids(request) == ["log-n", "rec"]
  assert request.score == 1.0
  assert request.variants == [followup.Variant("a", "O(log n)")]
  assert protocol.followup_line(followup.default(request))
    == "{\"type\":\"followup\",\"req\":\"r13\",\"pick\":\"log-n\",\"ask\":null,\"source\":\"default\"}"
  let assert protocol.OfferFollowup(none) =
    protocol.parse(
      "{\"op\":\"offer_followup\",\"req\":\"r14\",\"eligible\":[]}",
    )
  assert followup.default(none).pick == None
}

pub fn eligible_items_may_be_objects_test() {
  // Protocol v1.1: {id, kind, ask}, mixed with bare ids.
  let assert protocol.OfferFollowup(request) =
    protocol.parse(
      "{\"op\":\"offer_followup\",\"req\":\"r1\",\"eligible\":[{\"id\":\"log-n\",\"kind\":\"faster\",\"ask\":\"Can you do it in O(log n)?\"},\"rec\",{\"id\":\"x\"}]}",
    )
  assert request.eligible
    == [
      followup.Eligible("log-n", "faster", "Can you do it in O(log n)?"),
      followup.Eligible("rec", "", ""),
      followup.Eligible("x", "", ""),
    ]
  assert followup.default(request).pick == Some("log-n")
}

pub fn parse_quit_blank_and_junk_test() {
  assert protocol.parse("{\"op\":\"quit\"}") == protocol.Quit
  assert protocol.parse("") == protocol.Blank
  let assert protocol.Invalid(req: None, ..) = protocol.parse("{")
  let assert protocol.Invalid(req: Some("r9"), ..) =
    protocol.parse("{\"op\":\"dance\",\"req\":\"r9\"}")
  let assert protocol.Invalid(req: Some("r8"), ..) =
    protocol.parse("{\"req\":\"r8\"}")
}

pub fn lines_test() {
  // v1.3: still protocol 1 (an old TUI reads it as a whole number), with
  // the minor version and what this daemon can do beside it.
  assert protocol.ready(["history", "coach"])
    == "{\"type\":\"ready\",\"protocol\":1,\"version\":\"1.3\",\"capabilities\":[\"history\",\"coach\"]}"
  assert protocol.error_line(Some("r1"), "no")
    == "{\"type\":\"error\",\"req\":\"r1\",\"message\":\"no\"}"
}

pub fn coach_ops_parse_test() {
  assert protocol.parse(
      "{\"op\":\"coach_open\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"cbs01\",\"session\":\"17\",\"system\":\"be brief\"}",
    )
    == protocol.CoachOpen(coach.Open(
      req: "c7",
      concept: "bs",
      stem: "cbs01",
      session: "17",
      system: Some("be brief"),
    ))
  // No system: claude runs without one. No req, concept or stem: invalid.
  let assert protocol.CoachOpen(coach.Open(system: None, ..)) =
    protocol.parse(
      "{\"op\":\"coach_open\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"s\"}",
    )
  let assert protocol.Invalid(req: None, ..) =
    protocol.parse("{\"op\":\"coach_open\",\"concept\":\"bs\",\"stem\":\"s\"}")
  let assert protocol.Invalid(req: Some("c1"), ..) =
    protocol.parse("{\"op\":\"coach_open\",\"req\":\"c1\",\"stem\":\"s\"}")
  assert protocol.parse(
      "{\"op\":\"coach_turn\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"s\",\"text\":\"EVENT\",\"reason\":\"asked\"}",
    )
    == protocol.CoachTurn(Some("c7"), "bs", "s", "EVENT", "asked")
  let assert protocol.Invalid(..) =
    protocol.parse("{\"op\":\"coach_turn\",\"req\":\"c7\"}")
  assert protocol.parse(
      "{\"op\":\"coach_close\",\"concept\":\"bs\",\"stem\":\"s\"}",
    )
    == protocol.CoachClose(None, "bs", "s")
}

pub fn coach_lines_test() {
  let open = coach.Open("c7", "bs", "s", "17", None)
  assert coach.reply_line(
      open,
      coach.Said("{\"kind\":\"hint\",\"line\":\"12\",\"text\":\"mid\"}", False),
    )
    == "{\"type\":\"coach_reply\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"s\",\"text\":\"{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":\\\"12\\\",\\\"text\\\":\\\"mid\\\"}\",\"error\":false,\"line\":12}"
  assert coach.status_line(open, "error", "gone")
    == "{\"type\":\"coach_status\",\"req\":\"c7\",\"concept\":\"bs\",\"stem\":\"s\",\"status\":\"error\",\"message\":\"gone\"}"
  assert coach.line_of("no json") == None
  assert coach.line_of("```{\"kind\":\"ok\",\"line\":null,\"text\":\"x\"}```")
    == None
  assert coach.line_of("{\"kind\":\"ok\",\"line\":3,\"text\":\"x\"}") == Some(3)
}

pub fn coach_stream_json_test() {
  // As the TUI reads it: assistant text adds up; the result ends the turn,
  // its own text first.
  let assert #(so_far, None) =
    coach.read_line(
      "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"he\"},{\"type\":\"tool_use\"}]}}",
      "",
    )
  assert so_far == "he"
  let assert #(so_far, None) = coach.read_line("{\"type\":\"system\"}", so_far)
  assert coach.read_line(
      "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"\"}",
      so_far <> "llo",
    )
    == #("", Some(coach.Said("hello", False)))
  assert coach.read_line(
      "{\"type\":\"result\",\"subtype\":\"error_max_turns\",\"result\":\"x\"}",
      "",
    )
    == #("", Some(coach.Said("x", True)))
  assert coach.read_line("not json", "a") == #("a", None)
  assert coach.user_line("hi")
    == "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"hi\"}}"
}

pub fn coach_command_test() {
  assert coach.from_env(Ok("0"), Ok("fake"), True) == coach.Off
  assert coach.from_env(Error(Nil), Ok("fake"), False) == coach.Shell("fake")
  assert coach.from_env(Error(Nil), Ok(""), True) == coach.Claude
  assert coach.from_env(Error(Nil), Error(Nil), False) == coach.Off
  assert coach.command_line(coach.Shell("node x.mjs"), Some("p"))
    == #("/bin/sh", ["-c", "exec node x.mjs"])
  let assert #("claude", args) =
    coach.command_line(coach.Claude, Some("the prompt"))
  assert list.take(list.reverse(args), 2) == ["the prompt", "--system-prompt"]
  assert list.contains(args, "haiku") && list.contains(args, "stream-json")
  let #(_, args) = coach.command_line(coach.Claude, None)
  assert !list.contains(args, "--system-prompt")
  assert coach.timeout_from_env(Ok("250")) == 250
  assert coach.timeout_from_env(Ok("x")) == coach.default_timeout_ms
}

pub fn judge_answer_check_test() {
  let request =
    followup.Request(
      req: None,
      concept: "c",
      stem: "s",
      eligible: [followup.Eligible("log-n", "faster", "")],
      code: "",
      variants: [],
      help: 5,
      score: 0.5,
    )
  assert followup.accept(request, Some("log-n"), Some("Now in O(log n)?"))
  assert followup.accept(request, None, None)
  assert !followup.accept(request, Some("other"), None)
  assert !followup.accept(request, Some("log-n"), Some(string.repeat("a", 201)))
}
