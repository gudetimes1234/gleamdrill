//// A question's coach transcript: the state of a coach run (one waggle run
//// per question, id `<concept>/<stem>/<session>`, logs in `coachd/coach/`).
//// Folded from the run's log by a pure `apply`, like a concept's state:
//// every open, turn, reply and close, in order. `coachd transcript` prints
//// it.

import coachd/history
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import waggle/disk

pub type Entry {
  /// A coach process was started for the question (`req` is the TUI's
  /// `coach_open`), running `command` (`claude` or `shell`).
  Opened(at: Int, req: String, command: String)
  /// The TUI's turn, as the coach was told it.
  Turned(at: Int, req: String, reason: String, text: String)
  /// The coach's answer to a turn: claude's result text, whether claude
  /// reported an error, and the line it named if the answer reads as JSON
  /// with one.
  Replied(
    at: Int,
    req: String,
    text: String,
    line: Option(Int),
    error: Bool,
    ms: Int,
  )
  /// The process ended: closed by the TUI, timed out, or crashed (`error`).
  Closed(at: Int, req: String, why: String, error: Bool)
}

pub type Transcript {
  Transcript(
    question: String,
    /// Newest first.
    entries: List(Entry),
    seen: Set(String),
  )
}

pub fn init(question: String) -> Transcript {
  Transcript(question:, entries: [], seen: set.new())
}

/// The run's apply: each event is its JSON text. A repeated id (an append
/// retried after a crash) or an event it can't read changes nothing.
pub fn apply_json(t: Transcript, text: String) -> Transcript {
  case json.parse(text, decoder()) {
    Ok(#(id, entry)) ->
      case set.contains(t.seen, id) {
        True -> t
        False ->
          Transcript(
            ..t,
            entries: [entry, ..t.entries],
            seen: set.insert(t.seen, id),
          )
      }
    Error(_) -> t
  }
}

/// The entries, oldest first.
pub fn entries(t: Transcript) -> List(Entry) {
  list.reverse(t.entries)
}

/// Fold a log's events.
pub fn from_events(question: String, events: List(String)) -> Transcript {
  list.fold(events, init(question), apply_json)
}

fn decoder() -> Decoder(#(String, Entry)) {
  use id <- decode.field("id", decode.string)
  use kind <- decode.field("type", decode.string)
  use at <- decode.optional_field("at", 0, decode.int)
  use req <- decode.optional_field("req", "", decode.string)
  let entry = case kind {
    "coach_opened" -> {
      use command <- decode.optional_field("command", "", decode.string)
      decode.success(Opened(at:, req:, command:))
    }
    "coach_turn" -> {
      use reason <- decode.optional_field("reason", "", decode.string)
      use text <- decode.field("text", decode.string)
      decode.success(Turned(at:, req:, reason:, text:))
    }
    "coach_reply" -> {
      use text <- decode.field("text", decode.string)
      use line <- decode.optional_field(
        "line",
        None,
        decode.optional(decode.int),
      )
      use error <- decode.optional_field("error", False, decode.bool)
      use ms <- decode.optional_field("ms", 0, decode.int)
      decode.success(Replied(at:, req:, text:, line:, error:, ms:))
    }
    "coach_closed" -> {
      use why <- decode.optional_field("why", "", decode.string)
      use error <- decode.optional_field("error", False, decode.bool)
      decode.success(Closed(at:, req:, why:, error:))
    }
    _ -> decode.failure(Closed(0, "", "", False), "a coach event")
  }
  decode.map(entry, fn(entry) { #(id, entry) })
}

/// The transcript as text: one block per entry, the time since the first
/// entry first.
pub fn render(t: Transcript) -> String {
  let entries = entries(t)
  let start = case entries {
    [first, ..] -> first.at
    [] -> 0
  }
  let blocks =
    list.map(entries, fn(entry) {
      let when = seconds(entry.at - start)
      case entry {
        Opened(req:, command:, ..) ->
          when <> " opened " <> req <> " (" <> command <> ")"
        Turned(req:, reason:, text:, ..) ->
          when <> " turn " <> req <> " (" <> reason <> ")\n" <> indent(text)
        Replied(req:, text:, line:, error:, ms:, ..) ->
          when
          <> " reply "
          <> req
          <> " in "
          <> int.to_string(ms)
          <> " ms"
          <> case line {
            Some(n) -> ", line " <> int.to_string(n)
            None -> ""
          }
          <> case error {
            True -> ", an error"
            False -> ""
          }
          <> "\n"
          <> indent(text)
        Closed(req:, why:, error:, ..) ->
          when
          <> " closed "
          <> req
          <> ": "
          <> why
          <> case error {
            True -> " (an error)"
            False -> ""
          }
      }
    })
  string.join(["# " <> t.question, ..blocks], "\n\n") <> "\n"
}

fn seconds(ms: Int) -> String {
  "+" <> float.to_string(int.to_float(ms / 100) /. 10.0) <> "s"
}

fn indent(text: String) -> String {
  string.split(text, "\n")
  |> list.map(fn(line) { "    " <> line })
  |> string.join("\n")
}

// ---------------------------------------------------------------- the CLI

pub const usage =
  "usage: entrypoint.sh run transcript [--coach-dir DIR] [QUESTION]
  With no QUESTION: every question with a coach log, one per line
  (<concept>/<stem>/<session>). With one: its transcript."

/// `coachd transcript`: read-only, so safe while a daemon runs.
pub fn run(args: List(String), coach_dir: String) -> Result(String, String) {
  case args {
    ["--coach-dir", dir, ..rest] -> run(rest, dir)
    ["--help"] | ["-h"] -> Ok(usage)
    [] ->
      history.concepts(coach_dir)
      |> result.map(fn(ids) {
        case ids {
          [] -> "no coach logs in " <> coach_dir
          ids -> string.join(ids, "\n")
        }
      })
    [question] ->
      case rescue(fn() { disk.logs(coach_dir)(question).read() }) {
        Ok([]) -> Error("no coach log for " <> question <> " in " <> coach_dir)
        Ok(events) -> Ok(from_events(question, events) |> render)
        Error(why) ->
          Error("couldn't read the log of " <> question <> ": " <> why)
      }
    _ -> Error(usage)
  }
}

@external(erlang, "coachd_ffi", "rescue")
fn rescue(f: fn() -> a) -> Result(a, String)
