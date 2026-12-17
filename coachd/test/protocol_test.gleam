import coachd/followup
import coachd/protocol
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
  assert protocol.ready() == "{\"type\":\"ready\",\"protocol\":1}"
  assert protocol.error_line(Some("r1"), "no")
    == "{\"type\":\"error\",\"req\":\"r1\",\"message\":\"no\"}"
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
