//// The events the TUI sends (protocol v1, "EVENT"), decoded from JSON.
////
//// The log stores each event as its JSON text (`coachd/store`), not as an
//// Erlang term of this type, so the type can change without leaving old logs
//// unreadable: `state.apply_logged` decodes every event again on replay.
//// Anything that doesn't decode (an unknown `type`, a known type missing a
//// field it needs, broken JSON) becomes `Unknown`, which `apply` ignores.
//// The event's `id` is waggle's: a repeat never reaches `apply`.

import coachd/understanding.{type Outcome}
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json
import gleam/option.{type Option, None}

/// Fields every event carries, plus what its `type` adds.
pub type Event {
  Event(concept: String, session: String, at: Int, body: Body)
}

pub type Body {
  SessionStarted(r: Float)
  QuestionStarted(stem: String, help: Int)
  /// v1.2: `failing_cases`, the labels of the cases that failed (empty when
  /// an older TUI sent none).
  Ran(
    stem: String,
    passed: Bool,
    failing: Int,
    failing_cases: List(String),
    followup: Option(String),
  )
  Hint(stem: String, asked: Bool)
  HelpNudged(stem: String, delta: Int)
  FollowupOffered(stem: String, followup: String)
  FollowupOutcome(stem: String, followup: String, outcome: Outcome)
  QuestionFinished(
    stem: String,
    rating: Option(Int),
    runs_to_pass: Option(Int),
    runs_total: Int,
    asked_hints: Int,
    auto_hints: Int,
    seconds: Float,
    skipped: Bool,
  )
  JudgeSaid(stem: String, approach: String, note: String)
  /// v1.2: what the coach's strip showed on a step.
  CoachSaid(stem: String, line: Option(Int), text: String)
  /// v1.4: the coach named the same issue `times` times in a row on a
  /// question (2 or more), its newest words `text`: the learner kept not
  /// fixing it, so it is a recurring mistake.
  CoachRepeated(stem: String, line: Option(Int), text: String, times: Int)
  SessionEnded(fsrs_rating: Int, due_at: Int)
  Unknown
}

/// Decode one event from its JSON text. Never fails: what can't be read is
/// an event with an `Unknown` body.
pub fn from_json(text: String) -> Event {
  case json.parse(text, decoder()) {
    Ok(event) -> event
    Error(_) -> Event(concept: "", session: "", at: 0, body: Unknown)
  }
}

/// Whether the event is one `apply` acts on: a known type with the fields it
/// needs. Every such event gets a `state` line, even one that changes
/// nothing a state line shows.
pub fn counts(text: String) -> Bool {
  from_json(text).body != Unknown
}

/// What coachd on waggle 0.2 needed to count an event: a string `id` and
/// `concept`. Its `id` and `at`, to read a 0.2 log with (`coachd/store`).
pub fn legacy() -> Decoder(#(String, Int)) {
  use id <- decode.field("id", decode.string)
  use _concept <- decode.field("concept", decode.string)
  use at <- decode.optional_field("at", 0, whole())
  decode.success(#(id, at))
}

/// The concept an event belongs to, read without decoding the rest. The
/// daemon routes on this before the event reaches a run.
pub fn concept_decoder() -> Decoder(String) {
  use concept <- decode.field("concept", decode.string)
  decode.success(concept)
}

pub fn decoder() -> Decoder(Event) {
  use concept <- decode.field("concept", decode.string)
  use session <- decode.optional_field("session", "", decode.string)
  use at <- decode.optional_field("at", 0, whole())
  use kind <- decode.optional_field("type", "", decode.string)
  use body <- decode.then(body_decoder(kind))
  decode.success(Event(concept:, session:, at:, body:))
}

fn body_decoder(kind: String) -> Decoder(Body) {
  let body = case kind {
    "session_started" -> {
      use r <- decode.optional_field("r", 1.0, number())
      decode.success(SessionStarted(r:))
    }
    "question_started" -> {
      use stem <- decode.field("stem", decode.string)
      use help <- decode.optional_field("help", 10, whole())
      decode.success(QuestionStarted(stem:, help:))
    }
    "ran" -> {
      use stem <- decode.field("stem", decode.string)
      use passed <- decode.field("passed", decode.bool)
      use failing <- decode.optional_field("failing", 0, whole())
      use followup <- decode.optional_field(
        "followup",
        None,
        decode.optional(decode.string),
      )
      use failing_cases <- decode.optional_field(
        "failing_cases",
        [],
        decode.one_of(decode.list(decode.string), [decode.success([])]),
      )
      decode.success(Ran(stem:, passed:, failing:, failing_cases:, followup:))
    }
    "hint" -> {
      use stem <- decode.field("stem", decode.string)
      use asked <- decode.optional_field("asked", False, decode.bool)
      decode.success(Hint(stem:, asked:))
    }
    "help_nudged" -> {
      use stem <- decode.field("stem", decode.string)
      use delta <- decode.field("delta", whole())
      decode.success(HelpNudged(stem:, delta:))
    }
    "followup_offered" -> {
      use stem <- decode.field("stem", decode.string)
      use followup <- decode.field("followup", decode.string)
      decode.success(FollowupOffered(stem:, followup:))
    }
    "followup_outcome" -> {
      use stem <- decode.field("stem", decode.string)
      use followup <- decode.field("followup", decode.string)
      use outcome <- decode.field("outcome", outcome_decoder())
      decode.success(FollowupOutcome(stem:, followup:, outcome:))
    }
    "question_finished" -> {
      use stem <- decode.field("stem", decode.string)
      use rating <- decode.optional_field(
        "rating",
        None,
        decode.optional(whole()),
      )
      use runs_to_pass <- decode.optional_field(
        "runs_to_pass",
        None,
        decode.optional(whole()),
      )
      use runs_total <- decode.optional_field("runs_total", 0, whole())
      use asked_hints <- decode.optional_field("asked_hints", 0, whole())
      use auto_hints <- decode.optional_field("auto_hints", 0, whole())
      use seconds <- decode.optional_field("seconds", 0.0, number())
      use skipped <- decode.optional_field("skipped", False, decode.bool)
      decode.success(QuestionFinished(
        stem:,
        rating:,
        runs_to_pass:,
        runs_total:,
        asked_hints:,
        auto_hints:,
        seconds:,
        skipped:,
      ))
    }
    "judge_said" -> {
      use stem <- decode.field("stem", decode.string)
      use approach <- decode.optional_field("approach", "", decode.string)
      use note <- decode.optional_field("note", "", decode.string)
      decode.success(JudgeSaid(stem:, approach:, note:))
    }
    "coach_said" -> {
      use stem <- decode.field("stem", decode.string)
      use line <- decode.optional_field(
        "line",
        None,
        decode.one_of(decode.optional(whole()), [decode.success(None)]),
      )
      use text <- decode.optional_field("text", "", decode.string)
      decode.success(CoachSaid(stem:, line:, text:))
    }
    "coach_repeated" -> {
      use stem <- decode.field("stem", decode.string)
      use line <- decode.optional_field(
        "line",
        None,
        decode.one_of(decode.optional(whole()), [decode.success(None)]),
      )
      use text <- decode.optional_field("text", "", decode.string)
      use times <- decode.field("times", whole())
      decode.success(CoachRepeated(stem:, line:, text:, times:))
    }
    "session_ended" -> {
      use fsrs_rating <- decode.optional_field("fsrs_rating", 0, whole())
      use due_at <- decode.optional_field("due_at", 0, whole())
      decode.success(SessionEnded(fsrs_rating:, due_at:))
    }
    _ -> decode.success(Unknown)
  }
  // A known type with a field missing or of the wrong kind is ignored too,
  // rather than failing the whole event.
  decode.one_of(body, [decode.success(Unknown)])
}

pub fn outcome_decoder() -> Decoder(Outcome) {
  use text <- decode.then(decode.string)
  case outcome_from_string(text) {
    Ok(outcome) -> decode.success(outcome)
    Error(Nil) -> decode.failure(understanding.Declined, "Outcome")
  }
}

pub fn outcome_from_string(text: String) -> Result(Outcome, Nil) {
  case text {
    "met_already" -> Ok(understanding.MetAlready)
    "passed" -> Ok(understanding.Passed)
    "failed" -> Ok(understanding.Failed)
    "declined" -> Ok(understanding.Declined)
    _ -> Error(Nil)
  }
}

pub fn outcome_to_string(outcome: Outcome) -> String {
  case outcome {
    understanding.MetAlready -> "met_already"
    understanding.Passed -> "passed"
    understanding.Failed -> "failed"
    understanding.Declined -> "declined"
  }
}

/// A float that may arrive as an integer: JavaScript writes `1.0` as `1`.
pub fn number() -> Decoder(Float) {
  decode.one_of(decode.float, [decode.map(decode.int, int.to_float)])
}

/// An integer that may arrive with a fractional part; it is truncated.
pub fn whole() -> Decoder(Int) {
  decode.one_of(decode.int, [decode.map(decode.float, float.truncate)])
}
