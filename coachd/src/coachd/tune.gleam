//// `coachd tune`: replay every concept's log with candidate formula numbers
//// and print where score and help would have ended, beside where they are
//// now. Read-only: it reads the log files and starts no run, so it is safe
//// while a daemon runs.
////
////     entrypoint.sh run tune [--runs-dir DIR] [key=value ...]
////
//// Keys are the fields of `understanding.Params` (`alpha_fast=0.6`,
//// `help_max_drop=3`, ...). The runs folder defaults to the daemon's
//// (`$XDG_DATA_HOME/gleamdrill/coachd/runs`).

import coachd/state.{type State}
import coachd/understanding.{type Params, Params}
import gleam/bit_array
import gleam/bool
import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import simplifile
import waggle
import waggle/disk

pub const usage =
  "usage: entrypoint.sh run tune [--runs-dir DIR] [key=value ...]

Replays every concept's log with the formula numbers given and prints where
score and help would have ended, beside where they are now. Read-only.

keys (default): run_cost (0.15) hint_cost (0.1) rating_weight (0.6)
  performance_weight (0.4) cap (0.3) alpha_fast (0.5) alpha_slow (0.3)
  fast_questions (3) followup_gain (0.15) followup_loss (0.05)
  followup_floor (0.6) help_max_drop (2) fast_return (2) slip (0.2)"

/// One concept: its rated questions, and its score and help now and with
/// the candidate numbers.
pub type Row {
  Row(
    concept: String,
    questions: Int,
    now: #(Float, Int),
    candidate: #(Float, Int),
  )
}

/// Run `tune` with its arguments: the text to print, or why not.
pub fn run(
  args: List(String),
  default_runs_dir: String,
) -> Result(String, String) {
  use <- bool.guard(
    list.contains(args, "--help") || list.contains(args, "-h"),
    Ok(usage),
  )
  use #(runs_dir, params) <- result.try(parse_args(
    args,
    default_runs_dir,
    understanding.default_params(),
  ))
  use rows <- result.map(rows(runs_dir, params))
  report(runs_dir, params, rows)
}

fn parse_args(
  args: List(String),
  runs_dir: String,
  params: Params,
) -> Result(#(String, Params), String) {
  case args {
    [] -> Ok(#(runs_dir, params))
    ["--runs-dir", dir, ..rest] -> parse_args(rest, dir, params)
    [arg, ..rest] ->
      case string.split_once(arg, "=") {
        Ok(#(key, value)) -> {
          use params <- result.try(set(params, key, value))
          parse_args(rest, runs_dir, params)
        }
        Error(Nil) -> Error("not key=value: " <> arg <> "\n\n" <> usage)
      }
  }
}

/// `params` with `key` set to `value`.
pub fn set(
  params: Params,
  key: String,
  value: String,
) -> Result(Params, String) {
  let number = fn(apply: fn(Float) -> Params) {
    case float.parse(value), int.parse(value) {
      Ok(x), _ -> Ok(apply(x))
      _, Ok(n) -> Ok(apply(int.to_float(n)))
      _, _ -> Error(key <> " needs a number, not " <> value)
    }
  }
  let whole = fn(apply: fn(Int) -> Params) {
    case int.parse(value) {
      Ok(n) -> Ok(apply(n))
      Error(Nil) -> Error(key <> " needs a whole number, not " <> value)
    }
  }
  case key {
    "run_cost" -> number(fn(x) { Params(..params, run_cost: x) })
    "hint_cost" -> number(fn(x) { Params(..params, hint_cost: x) })
    "rating_weight" -> number(fn(x) { Params(..params, rating_weight: x) })
    "performance_weight" ->
      number(fn(x) { Params(..params, performance_weight: x) })
    "cap" -> number(fn(x) { Params(..params, cap: x) })
    "alpha_fast" -> number(fn(x) { Params(..params, alpha_fast: x) })
    "alpha_slow" -> number(fn(x) { Params(..params, alpha_slow: x) })
    "fast_questions" -> whole(fn(n) { Params(..params, fast_questions: n) })
    "followup_gain" -> number(fn(x) { Params(..params, followup_gain: x) })
    "followup_loss" -> number(fn(x) { Params(..params, followup_loss: x) })
    "followup_floor" -> number(fn(x) { Params(..params, followup_floor: x) })
    "help_max_drop" -> whole(fn(n) { Params(..params, help_max_drop: n) })
    "fast_return" -> whole(fn(n) { Params(..params, fast_return: n) })
    "slip" -> number(fn(x) { Params(..params, slip: x) })
    _ -> Error("unknown key: " <> key <> "\n\n" <> usage)
  }
}

/// Every concept with a log in `runs_dir`, by name.
pub fn rows(runs_dir: String, params: Params) -> Result(List(Row), String) {
  use names <- result.map(
    simplifile.read_directory(runs_dir)
    |> result.map_error(fn(e) {
      "can't read " <> runs_dir <> ": " <> simplifile.describe_error(e)
    }),
  )
  names
  |> list.filter_map(concept_of)
  |> list.sort(string.compare)
  |> list.map(fn(concept) {
    let log = disk.logs(runs_dir)(concept)
    let now = last(waggle.history(log, state.init(concept), state.apply_json))
    let candidate =
      last(waggle.history(
        log,
        state.init(concept),
        state.apply_json_with(params),
      ))
    Row(
      concept:,
      questions: now.questions,
      now: #(now.score, now.help),
      candidate: #(candidate.score, candidate.help),
    )
  })
}

/// The concept a log file is for: its name is the id in URL-safe base64.
fn concept_of(file: String) -> Result(String, Nil) {
  use stem <- result.try(case string.ends_with(file, ".log") {
    True -> Ok(string.drop_end(file, 4))
    False -> Error(Nil)
  })
  use bits <- result.try(bit_array.base64_url_decode(stem))
  bit_array.to_string(bits)
}

fn last(states: List(State)) -> State {
  let assert Ok(s) = list.last(states)
  s
}

pub fn report(runs_dir: String, params: Params, rows: List(Row)) -> String {
  let changed = changes(understanding.default_params(), params)
  let header = case changed {
    [] -> "candidate: the current numbers (give key=value to change one)"
    _ -> "candidate: " <> string.join(changed, ", ")
  }
  let width =
    list.fold(rows, string.length("concept"), fn(w, row) {
      int.max(w, string.length(row.concept))
    })
  let line = fn(cells: List(String)) {
    let assert [first, ..rest] = cells
    string.pad_end(first, width, " ")
    <> string.concat(list.map(rest, fn(c) { string.pad_start(c, 11, " ") }))
  }
  let table = case rows {
    [] -> ["no concept logs in " <> runs_dir]
    _ -> [
      line([
        "concept",
        "questions",
        "score now",
        "score new",
        "help now",
        "help new",
      ]),
      ..list.map(rows, fn(row) {
        line([
          row.concept,
          int.to_string(row.questions),
          two(row.now.0),
          two(row.candidate.0),
          int.to_string(row.now.1),
          int.to_string(row.candidate.1),
        ])
      })
    ]
  }
  string.join([header, "", ..table], "\n")
}

/// The keys whose values differ, as `key=new (was old)`.
fn changes(old: Params, new: Params) -> List(String) {
  let f = fn(key, a: Float, b: Float) {
    case a == b {
      True -> Error(Nil)
      False ->
        Ok(
          key
          <> "="
          <> float.to_string(b)
          <> " (was "
          <> float.to_string(a)
          <> ")",
        )
    }
  }
  let i = fn(key, a: Int, b: Int) {
    case a == b {
      True -> Error(Nil)
      False ->
        Ok(
          key <> "=" <> int.to_string(b) <> " (was " <> int.to_string(a) <> ")",
        )
    }
  }
  [
    f("run_cost", old.run_cost, new.run_cost),
    f("hint_cost", old.hint_cost, new.hint_cost),
    f("rating_weight", old.rating_weight, new.rating_weight),
    f("performance_weight", old.performance_weight, new.performance_weight),
    f("cap", old.cap, new.cap),
    f("alpha_fast", old.alpha_fast, new.alpha_fast),
    f("alpha_slow", old.alpha_slow, new.alpha_slow),
    i("fast_questions", old.fast_questions, new.fast_questions),
    f("followup_gain", old.followup_gain, new.followup_gain),
    f("followup_loss", old.followup_loss, new.followup_loss),
    f("followup_floor", old.followup_floor, new.followup_floor),
    i("help_max_drop", old.help_max_drop, new.help_max_drop),
    i("fast_return", old.fast_return, new.fast_return),
    f("slip", old.slip, new.slip),
  ]
  |> result.values
}

/// `x` with two decimal places.
fn two(x: Float) -> String {
  let hundredths = float.round(x *. 100.0)
  int.to_string(hundredths / 100)
  <> "."
  <> string.pad_start(int.to_string(hundredths % 100), 2, "0")
}
