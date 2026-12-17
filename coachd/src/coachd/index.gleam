//// `memory/index.md`: one table across every concept (score, help,
//// questions, last practised, next due), sorted by next due. The scribe
//// rewrites it whenever a concept's row changes, and builds it from every
//// log at start-up. Like the concept pages it is never read back, except a
//// `## My notes` section the person may add at the bottom, kept byte for
//// byte (none is created).

import coachd/history
import coachd/memory
import coachd/state.{type State}
import gleam/bit_array
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import simplifile
import waggle/disk

/// One concept's line in the index.
pub type Row {
  Row(
    concept: String,
    score: Float,
    help: Int,
    questions: Int,
    /// When its last question finished, unix ms.
    last_practised: Option(Int),
    /// When FSRS next wants it, unix ms.
    due_at: Option(Int),
  )
}

pub fn row(state: State) -> Row {
  Row(
    concept: state.concept,
    score: state.score,
    help: state.help,
    questions: state.questions,
    last_practised: state.last_practised,
    due_at: state.due_at,
  )
}

pub fn path(memory_dir: String) -> String {
  memory_dir <> "/index.md"
}

/// Next due first (a concept with no date last), then by concept.
pub fn sort(rows: List(Row)) -> List(Row) {
  list.sort(rows, fn(a, b) {
    case a.due_at, b.due_at {
      Some(x), Some(y) -> int.compare(x, y)
      Some(_), None -> order.Lt
      None, Some(_) -> order.Gt
      None, None -> order.Eq
    }
    |> order.break_tie(string.compare(a.concept, b.concept))
  })
}

/// The generated index. `date` turns unix ms into the date shown
/// (`local_date` in the daemon).
pub fn render(rows: List(Row), date: fn(Int) -> String) -> String {
  let table = case sort(rows) {
    [] -> "No concepts yet.\n"
    rows ->
      "| Concept | Score | Help | Questions | Last practised | Next due |\n"
      <> "|---|---|---|---|---|---|\n"
      <> string.concat(
        list.map(rows, fn(r) {
          "| "
          <> string.replace(r.concept, "|", "\\|")
          <> " | "
          <> int.to_string(float.round(r.score *. 100.0))
          <> "% | "
          <> int.to_string(r.help)
          <> " | "
          <> int.to_string(r.questions)
          <> " | "
          <> option.map(r.last_practised, date) |> option.unwrap("–")
          <> " | "
          <> option.map(r.due_at, date) |> option.unwrap("–")
          <> " |\n"
        }),
      )
  }
  "# Concepts\n\n"
  <> "<!-- Written by coachd from its event logs whenever a concept changes. Sorted by next due. Each concept has its own page beside this one. -->\n\n"
  <> table
  <> "\n"
}

/// Rewrite `memory/index.md`, keeping a `## My notes` section if the person
/// added one.
pub fn write(
  memory_dir: String,
  rows: List(Row),
) -> Result(Nil, simplifile.FileError) {
  let file = path(memory_dir)
  let notes = case memory.find_my_notes(memory.read(file)) {
    Ok(notes) -> notes
    Error(Nil) -> <<>>
  }
  memory.replace(
    memory_dir,
    file,
    bit_array.append(<<render(rows, local_date):utf8>>, notes),
  )
}

/// Every concept's row, replayed from its log in `runs_dir` with
/// `state.apply_json` (a fold, the same one a run does on waking): no run
/// is started. No folder yet means no rows.
pub fn from_logs(runs_dir: String) -> List(Row) {
  case history.concepts(runs_dir) {
    Error(_) -> []
    Ok(concepts) ->
      list.map(concepts, fn(concept) {
        disk.logs(runs_dir)(concept).read()
        |> list.fold(state.init(concept), state.apply_json)
        |> row
      })
  }
}

/// A unix time in ms as the local date, YYYY-MM-DD.
pub fn local_date(ms: Int) -> String {
  let #(y, m, d) = ffi_local_date(ms)
  int.to_string(y) <> "-" <> two(m) <> "-" <> two(d)
}

fn two(n: Int) -> String {
  string.pad_start(int.to_string(n), 2, "0")
}

@external(erlang, "coachd_ffi", "local_date")
fn ffi_local_date(ms: Int) -> #(Int, Int, Int)
