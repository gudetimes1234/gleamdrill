//// A concept's progress over time: its score, help level and question count
//// after each rated question, worked out from its log with
//// `waggle.history`. Pure, given the log's events: nothing here starts a
//// run, so it is safe while the run writes, and the same code replays a log
//// with other formula numbers (`coachd tune`).

import coachd/event
import coachd/state.{type State}
import gleam/bit_array
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string
import simplifile
import waggle

/// The state after one rated question, and when that question finished.
pub type Point {
  Point(at: Int, score: Float, help: Int, questions: Int)
}

/// One point per rated `question_finished`, oldest first. `events` is the
/// log's events (their JSON text), `apply` the fold to use (`state.apply_json`
/// with the formula numbers in use, or a candidate's).
///
/// `waggle.history` gives the state before any event and after each one; a
/// point is a state whose question count went up. A repeated id, an unknown
/// event or one that rates nothing leaves the count where it was, so it
/// makes no point.
pub fn points(
  events: List(String),
  concept: String,
  apply: fn(State, String) -> State,
) -> List(Point) {
  let log = waggle.Log(read: fn() { events }, write: fn(_) { Nil })
  let states = waggle.history(log, state.init(concept), apply)
  let assert [first, ..after] = states
  list.zip(events, after)
  |> list.fold(#(first.questions, []), fn(acc, pair) {
    let #(questions, points) = acc
    let #(text, s) = pair
    case s.questions > questions {
      True -> #(s.questions, [
        Point(
          at: event.from_json(text).at,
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

/// Every concept with a log in `runs_dir`, sorted. A log's file name is its
/// concept id in URL-safe base64 (`waggle/disk.logs`); other files are
/// skipped.
pub fn concepts(runs_dir: String) -> Result(List(String), String) {
  simplifile.read_directory(runs_dir)
  |> result.map_error(fn(e) {
    "can't read " <> runs_dir <> ": " <> simplifile.describe_error(e)
  })
  |> result.map(fn(names) {
    list.filter_map(names, concept_of) |> list.sort(string.compare)
  })
}

/// The concept a log file is for.
pub fn concept_of(file: String) -> Result(String, Nil) {
  use stem <- result.try(case string.ends_with(file, ".log") {
    True -> Ok(string.drop_end(file, 4))
    False -> Error(Nil)
  })
  use bits <- result.try(bit_array.base64_url_decode(stem))
  bit_array.to_string(bits)
}
