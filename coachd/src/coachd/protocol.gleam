//// Protocol v1: one JSON object per line. Ops come in on stdin, replies and
//// state lines go out on stdout. See docs/prd/coachd.md. v1.1-v1.3 are
//// additive; the `ready` line says `"protocol":1` still, with `version` and
//// `capabilities` beside it.

import coachd/coach
import coachd/event
import coachd/followup.{
  type Eligible, type Reply, type Request, Eligible, Request, Variant,
}
import coachd/history.{type Point}
import coachd/state.{type State}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result

pub const version = 1

/// The protocol's minor version, in the `ready` line.
pub const minor = "1.3"

pub type Op {
  /// `event` is the event's JSON text, as it goes into the log.
  Append(concept: String, id: String, event: String)
  Get(req: Option(String), concept: String)
  /// v1.2: the concept's score and help after each rated question.
  History(req: Option(String), concept: String)
  OfferFollowup(Request)
  /// v1.3: start the question's coach.
  CoachOpen(coach.Open)
  /// v1.3: a turn for the coach that `coach_open` `req` started (or, with no
  /// req, the one for the concept and stem).
  CoachTurn(
    req: Option(String),
    concept: String,
    stem: String,
    text: String,
    reason: String,
  )
  /// v1.3: stop it.
  CoachClose(req: Option(String), concept: String, stem: String)
  Quit
  /// A line that isn't a valid op. `req` is echoed back when there was one.
  Invalid(req: Option(String), message: String)
  /// An empty line: ignored.
  Blank
}

pub fn parse(line: String) -> Op {
  case line {
    "" -> Blank
    _ ->
      case json.parse(line, op_decoder()) {
        Ok(op) -> op
        Error(_) ->
          Invalid(
            req: json.parse(line, req_decoder()) |> result.unwrap(None),
            message: "not a valid op: " <> line,
          )
      }
  }
}

fn req_decoder() -> Decoder(Option(String)) {
  decode.optional_field(
    "req",
    None,
    decode.one_of(decode.optional(decode.string), [decode.success(None)]),
    decode.success,
  )
}

fn op_decoder() -> Decoder(Op) {
  use op <- decode.field("op", decode.string)
  use req <- decode.then(req_decoder())
  case op {
    "append" -> {
      use raw <- decode.optional_field("event", dynamic.nil(), decode.dynamic)
      decode.success(case decode.run(raw, routing_decoder()) {
        Ok(#(concept, id)) -> Append(concept:, id:, event: encode_dynamic(raw))
        Error(_) ->
          Invalid(
            req:,
            message: "append: the event needs non-empty string \"id\" and \"concept\" fields",
          )
      })
    }
    "get" -> {
      use concept <- decode.optional_field(
        "concept",
        None,
        decode.optional(decode.string),
      )
      decode.success(case concept {
        Some(concept) -> Get(req:, concept:)
        None -> Invalid(req:, message: "get: needs a string \"concept\"")
      })
    }
    "history" -> {
      use concept <- decode.optional_field(
        "concept",
        None,
        decode.optional(decode.string),
      )
      decode.success(case concept {
        Some(concept) -> History(req:, concept:)
        None -> Invalid(req:, message: "history: needs a string \"concept\"")
      })
    }
    "offer_followup" -> {
      use concept <- decode.optional_field("concept", "", decode.string)
      use stem <- decode.optional_field("stem", "", decode.string)
      use eligible <- decode.optional_field(
        "eligible",
        [],
        decode.list(eligible_decoder()),
      )
      use code <- decode.optional_field("code", "", decode.string)
      use variants <- decode.optional_field(
        "variants",
        [],
        decode.list({
          use label <- decode.optional_field("label", "", decode.string)
          use complexity <- decode.optional_field(
            "complexity",
            "",
            decode.string,
          )
          decode.success(Variant(label:, complexity:))
        }),
      )
      use help <- decode.optional_field("help", 10, event.whole())
      use score <- decode.optional_field("score", 0.0, event.number())
      decode.success(
        OfferFollowup(Request(
          req:,
          concept:,
          stem:,
          eligible:,
          code:,
          variants:,
          help:,
          score:,
        )),
      )
    }
    "coach_open" -> {
      use concept <- decode.optional_field("concept", "", decode.string)
      use stem <- decode.optional_field("stem", "", decode.string)
      use session <- decode.optional_field("session", "", decode.string)
      use system <- decode.optional_field(
        "system",
        None,
        decode.optional(decode.string),
      )
      decode.success(case req, concept, stem {
        Some(req), concept, stem if concept != "" && stem != "" ->
          CoachOpen(coach.Open(req:, concept:, stem:, session:, system:))
        _, _, _ ->
          Invalid(
            req:,
            message: "coach_open: needs string \"req\", \"concept\" and \"stem\"",
          )
      })
    }
    "coach_turn" -> {
      use concept <- decode.optional_field("concept", "", decode.string)
      use stem <- decode.optional_field("stem", "", decode.string)
      use text <- decode.optional_field(
        "text",
        None,
        decode.optional(decode.string),
      )
      use reason <- decode.optional_field("reason", "", decode.string)
      decode.success(case text {
        Some(text) -> CoachTurn(req:, concept:, stem:, text:, reason:)
        None -> Invalid(req:, message: "coach_turn: needs a string \"text\"")
      })
    }
    "coach_close" -> {
      use concept <- decode.optional_field("concept", "", decode.string)
      use stem <- decode.optional_field("stem", "", decode.string)
      decode.success(CoachClose(req:, concept:, stem:))
    }
    "quit" -> decode.success(Quit)
    _ -> decode.success(Invalid(req:, message: "unknown op: " <> op))
  }
}

/// An event's concept and id: what the daemon needs to route it and to
/// confirm it reached the log. Both must be non-empty strings.
pub fn routing_decoder() -> Decoder(#(String, String)) {
  use concept <- decode.field("concept", decode.string)
  use id <- decode.field("id", decode.string)
  case concept, id {
    "", _ | _, "" -> decode.failure(#("", ""), "an id and a concept")
    _, _ -> decode.success(#(concept, id))
  }
}

/// v1: a bare id. v1.1: `{"id", "kind", "ask"}`.
fn eligible_decoder() -> Decoder(Eligible) {
  let bare =
    decode.map(decode.string, fn(id) { Eligible(id:, kind: "", ask: "") })
  let full = {
    use id <- decode.field("id", decode.string)
    use kind <- decode.optional_field("kind", "", decode.string)
    use ask <- decode.optional_field("ask", "", decode.string)
    decode.success(Eligible(id:, kind:, ask:))
  }
  decode.one_of(bare, [full])
}

// ---------------------------------------------------------------- replies

/// The first line. `capabilities` names what this daemon can do beyond v1:
/// `history` (v1.2), and `coach` (v1.3) when it can run a coach.
pub fn ready(capabilities: List(String)) -> String {
  json.object([
    #("type", json.string("ready")),
    #("protocol", json.int(version)),
    #("version", json.string(minor)),
    #("capabilities", json.array(capabilities, json.string)),
  ])
  |> json.to_string
}

pub fn state_line(
  concept: String,
  req: Option(String),
  state: State,
) -> String {
  json.object([
    #("type", json.string("state")),
    #("concept", json.string(concept)),
    #("req", json.nullable(req, json.string)),
    #("state", state.to_json(state)),
  ])
  |> json.to_string
}

/// The reply to `history` (v1.2).
pub fn history_line(
  concept: String,
  req: Option(String),
  points: List(Point),
) -> String {
  json.object([
    #("type", json.string("history")),
    #("req", json.nullable(req, json.string)),
    #("concept", json.string(concept)),
    #("points", json.array(points, history.point_to_json)),
  ])
  |> json.to_string
}

pub fn followup_line(reply: Reply) -> String {
  json.object([
    #("type", json.string("followup")),
    #("req", json.nullable(reply.req, json.string)),
    #("pick", json.nullable(reply.pick, json.string)),
    #("ask", json.nullable(reply.ask, json.string)),
    #("source", source(reply.source)),
  ])
  |> json.to_string
}

fn source(source: followup.Source) -> Json {
  json.string(case source {
    followup.Default -> "default"
    followup.Judge -> "judge"
  })
}

pub fn error_line(req: Option(String), message: String) -> String {
  json.object([
    #("type", json.string("error")),
    #("req", json.nullable(req, json.string)),
    #("message", json.string(message)),
  ])
  |> json.to_string
}

@external(erlang, "coachd_ffi", "encode_dynamic")
fn encode_dynamic(value: Dynamic) -> String
