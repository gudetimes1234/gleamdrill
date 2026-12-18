//// A concept's progress over time: its score, help level and question count
//// after each rated question, worked out from its log with `waggle.steps`.
//// Pure, given the log's events: nothing here starts a run, so it is safe
//// while the run writes, and the same code replays a log with other formula
//// numbers (`coachd tune`).

import coachd/event
import coachd/state.{type State}
import gleam/json.{type Json}
import gleam/list
import waggle.{type Logged}

/// The state after one rated question, and when that question finished.
pub type Point {
  Point(at: Int, score: Float, help: Int, questions: Int)
}

/// One point per rated `question_finished`, oldest first. `events` is the
/// log's events, `apply` the fold to use (`state.apply_logged`, or
/// `apply_logged_with` a candidate's numbers).
///
/// A point is a step whose question count went up. A repeated id is no step
/// at all, and an unknown event or one that rates nothing leaves the count
/// where it was, so neither makes a point.
pub fn points(
  events: List(Logged(String)),
  concept: String,
  apply: fn(State, Logged(String)) -> State,
) -> List(Point) {
  let init = state.init(concept)
  waggle.steps_logged(events, init, apply)
  |> list.fold(#(init.questions, []), fn(acc, step) {
    let #(questions, points) = acc
    let #(logged, s) = step
    case s.questions > questions {
      True -> #(s.questions, [
        Point(
          at: state.at(event.from_json(logged.event), logged),
          score: s.score,
          help: s.help,
          questions: s.questions,
        ),
        ..points
      ])
      False -> #(questions, points)
    }
  })
  |> fn(acc) { list.reverse(acc.1) }
}

pub fn point_to_json(point: Point) -> Json {
  json.object([
    #("at", json.int(point.at)),
    #("score", json.float(point.score)),
    #("help", json.int(point.help)),
    #("questions", json.int(point.questions)),
  ])
}
