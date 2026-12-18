//// One concept's state, folded from its events. `apply_logged` is the waggle
//// run's apply function: pure (no clock, files or models), it ignores events
//// it can't read, so a replay of the log always comes back to the same
//// state. waggle drops a repeated event id before `apply` sees it.

import coachd/event.{type Body, type Event, Event}
import coachd/understanding.{type Outcome, type Params}
import gleam/dict.{type Dict}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import waggle.{type Logged}

/// How many finished questions `recent` keeps, and judge notes kept.
pub const keep = 10

/// How many of the coach's words `coach_hints` keeps.
pub const keep_hints = 20

pub type State {
  State(
    concept: String,
    /// The understanding score U, 0..1.
    score: Float,
    /// The help level for the next question, 0..10.
    help: Int,
    /// Rated questions so far.
    questions: Int,
    /// The evidence `e` of the last rated question (0.0 before any).
    last_e: Float,
    sessions: Int,
    in_session: Bool,
    /// U at the start of the current (or last) session, after forgetting.
    session_score_start: Float,
    /// The last finished questions, newest first.
    recent: List(Recent),
    /// What the judge said (M3), newest first.
    judge_notes: List(JudgeNote),
    /// v1.2, for the memory page's recurring mistakes (Phase 3): by case
    /// label, how many runs failed it and in which questions.
    failing_cases: Dict(String, Failing),
    /// v1.2: what the coach's strip showed, newest first, the last
    /// `keep_hints`.
    coach_hints: List(CoachHint),
    /// v1.4: issues the coach had to name again and again on a question,
    /// newest first, the last `keep`: one entry per question and line, with
    /// the most times in a row it was named.
    repeats: List(Repeat),
    /// When the last question finished (its `at`, unix ms), for
    /// `memory/index.md`. `None` before any.
    last_practised: Option(Int),
    /// When FSRS next wants the concept (`session_ended`'s `due_at`, unix
    /// ms). `None` before any session ended with one.
    due_at: Option(Int),
    /// Follow-up outcomes of the question in progress, oldest first.
    pending: List(#(String, String, Outcome)),
  )
}

pub type Recent {
  Recent(
    stem: String,
    rating: Int,
    e: Float,
    runs_to_pass: Option(Int),
    asked_hints: Int,
    followups: List(#(String, Outcome)),
    skipped: Bool,
  )
}

pub type JudgeNote {
  JudgeNote(stem: String, approach: String, note: String)
}

/// A failing case label: how many runs failed it, and the questions (stems)
/// those runs were in, oldest first, each once.
pub type Failing {
  Failing(runs: Int, stems: List(String))
}

pub type CoachHint {
  CoachHint(stem: String, line: Option(Int), text: String)
}

pub type Repeat {
  Repeat(stem: String, line: Option(Int), text: String, times: Int)
}

/// A concept with no history: score 0, full help.
pub fn init(concept: String) -> State {
  State(
    concept:,
    score: 0.0,
    help: understanding.new_help,
    questions: 0,
    last_e: 0.0,
    sessions: 0,
    in_session: False,
    session_score_start: 0.0,
    recent: [],
    judge_notes: [],
    failing_cases: dict.new(),
    coach_hints: [],
    repeats: [],
    last_practised: None,
    due_at: None,
    pending: [],
  )
}

/// The run's apply function: the log holds each event's JSON text, in
/// waggle's envelope.
pub fn apply_logged(state: State, logged: Logged(String)) -> State {
  apply_logged_with(understanding.default_params())(state, logged)
}

/// `apply_logged` with other formula numbers (`coachd tune`).
pub fn apply_logged_with(params: Params) -> fn(State, Logged(String)) -> State {
  fn(state, logged: Logged(String)) {
    let ev = event.from_json(logged.event)
    apply_with(params, state, Event(..ev, at: at(ev, logged)))
  }
}

/// When an event happened: the `at` the TUI sent with it, else the time
/// the run wrote it. (0.2 logs read back with the TUI's `at`, or 0.)
pub fn at(ev: Event, logged: Logged(String)) -> Int {
  case ev.at {
    0 -> logged.at
    at -> at
  }
}

/// One event's JSON text, without an envelope (tests).
pub fn apply_json(state: State, text: String) -> State {
  apply(state, event.from_json(text))
}

pub fn apply(state: State, ev: Event) -> State {
  apply_with(understanding.default_params(), state, ev)
}

pub fn apply_with(params: Params, state: State, ev: Event) -> State {
  case ev.body {
    event.Unknown -> state
    body -> step(params, state, ev.at, body)
  }
}

/// `at` is the event's own time (0 when it had none): data like any other
/// field, so `apply` stays pure.
fn step(params: Params, state: State, at: Int, body: Body) -> State {
  case body {
    event.SessionStarted(r:) -> {
      let score = understanding.forget(state.score, r)
      State(
        ..state,
        score:,
        help: understanding.session_help(state.help, score),
        sessions: state.sessions + 1,
        in_session: True,
        session_score_start: score,
        pending: [],
      )
    }

    event.QuestionStarted(..) -> State(..state, pending: [])

    event.FollowupOutcome(stem:, followup:, outcome:) ->
      State(
        ..state,
        pending: list.append(state.pending, [
          #(stem, followup, outcome),
        ]),
      )

    // Skipped with no rating, or never rated: no evidence, nothing changes.
    event.QuestionFinished(rating: None, ..) ->
      State(..state, last_practised: practised(state, at), pending: [])

    event.QuestionFinished(
      stem:,
      rating: Some(rating),
      runs_to_pass:,
      asked_hints:,
      skipped:,
      ..,
    ) -> {
      let followups =
        list.filter_map(state.pending, fn(pending) {
          case pending {
            #(s, id, outcome) if s == stem -> Ok(#(id, outcome))
            _ -> Error(Nil)
          }
        })
      let p = understanding.performance(params, runs_to_pass, asked_hints)
      let e =
        understanding.evidence(
          params,
          rating,
          p,
          list.map(followups, fn(f) { f.1 }),
        )
      let score = understanding.update(params, state.score, e, state.questions)
      let help =
        understanding.next_help(params, state.help, state.score, e, score)
      let recent =
        Recent(
          stem:,
          rating:,
          e:,
          runs_to_pass:,
          asked_hints:,
          followups:,
          skipped:,
        )
      State(
        ..state,
        score:,
        help:,
        questions: state.questions + 1,
        last_e: e,
        recent: list.take([recent, ..state.recent], keep),
        last_practised: practised(state, at),
        pending: [],
      )
    }

    // A judge's answer with nothing to say about the approach adds no note.
    event.JudgeSaid(approach: "", note: "", ..) -> state

    event.JudgeSaid(stem:, approach:, note:) ->
      State(
        ..state,
        judge_notes: list.take(
          [JudgeNote(stem:, approach:, note:), ..state.judge_notes],
          keep,
        ),
      )

    // A `session_ended` without a `due_at` keeps the one before.
    event.SessionEnded(due_at:, ..) ->
      State(..state, in_session: False, due_at: case due_at > 0 {
        True -> Some(due_at)
        False -> state.due_at
      })

    event.Ran(stem:, failing_cases: labels, ..) ->
      State(
        ..state,
        failing_cases: list.fold(
          list.unique(labels),
          state.failing_cases,
          fn(counts, label) {
            dict.upsert(counts, label, fn(old) {
              case old {
                None -> Failing(runs: 1, stems: [stem])
                Some(Failing(runs:, stems:)) ->
                  Failing(
                    runs: runs + 1,
                    stems: case list.contains(stems, stem) {
                      True -> stems
                      False -> list.append(stems, [stem])
                    },
                  )
              }
            })
          },
        ),
      )

    event.CoachSaid(stem:, line:, text:) ->
      State(
        ..state,
        coach_hints: list.take(
          [CoachHint(stem:, line:, text:), ..state.coach_hints],
          keep_hints,
        ),
      )

    event.CoachRepeated(stem:, line:, text:, times:) ->
      State(..state, repeats: repeated(state.repeats, stem, line, text, times))

    event.Hint(..)
    | event.HelpNudged(..)
    | event.FollowupOffered(..)
    | event.Unknown -> state
  }
}

/// A repeat taken in: the same question and line as the newest entry
/// updates it (the most times, the newest words); anything else is a new
/// entry, and only the last `keep` stay.
fn repeated(
  repeats: List(Repeat),
  stem: String,
  line: Option(Int),
  text: String,
  times: Int,
) -> List(Repeat) {
  case repeats {
    [last, ..rest] if last.stem == stem && last.line == line -> [
      Repeat(stem:, line:, text:, times: int.max(last.times, times)),
      ..rest
    ]
    _ -> list.take([Repeat(stem:, line:, text:, times:), ..repeats], keep)
  }
}

/// A question finished at `at`: the newest time seen (an event without a
/// time leaves it as it was).
fn practised(state: State, at: Int) -> Option(Int) {
  case at > 0, state.last_practised {
    False, last -> last
    True, Some(last) if last > at -> Some(last)
    True, _ -> Some(at)
  }
}

/// STATE as the protocol sends it.
pub fn to_json(state: State) -> Json {
  json.object([
    #("score", json.float(state.score)),
    #("help", json.int(state.help)),
    #("questions", json.int(state.questions)),
    #("last_e", json.float(state.last_e)),
    #("sessions", json.int(state.sessions)),
    #("in_session", json.bool(state.in_session)),
    #("session_score_start", json.float(state.session_score_start)),
    #("recent", json.array(state.recent, recent_to_json)),
  ])
}

fn recent_to_json(recent: Recent) -> Json {
  json.object([
    #("stem", json.string(recent.stem)),
    #("rating", json.int(recent.rating)),
    #("e", json.float(recent.e)),
    #("runs_to_pass", json.nullable(recent.runs_to_pass, json.int)),
    #("asked_hints", json.int(recent.asked_hints)),
    #(
      "followups",
      json.array(recent.followups, fn(f) {
        json.object([
          #("id", json.string(f.0)),
          #("outcome", json.string(event.outcome_to_string(f.1))),
        ])
      }),
    ),
    #("skipped", json.bool(recent.skipped)),
  ])
}
