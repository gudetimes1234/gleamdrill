//// The live coach (protocol v1.3): Haiku through the `claude` CLI, kept
//// running for one question and spoken to in stream-json, as the TUI runs
//// it when the daemon is off (`tui/src/gleamdrill_tui/coach.gleam`). The TUI
//// still decides when to speak and what a turn says, and sends the system
//// prompt with `coach_open`, so the prompt lives in one place.
////
//// Each question's coach is a waggle worker (`waggle.start_worker`) on the
//// question's own run (id `<concept>/<stem>/<session>`, logs in
//// `coachd/coach/`). The worker starts the program (`waggle/process`) in a
//// temporary folder (`waggle/command.temp_dir`), takes turns from its inbox
//// to it and carries replies back. Stopping the worker, or its time running
//// out, kills the program and everything under it and removes the folder.
//// Every turn and every reply is emitted to the run (confirmed) before it
//// goes on, so the log holds the question's whole transcript. The worker's
//// own result is the `coach_closed` event.

import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import waggle
import waggle/command
import waggle/process.{type Child} as child
import waggle/serve

pub type Command {
  /// `GLEAMDRILL_COACH=0|off|false`, or no `claude` to run: `coach_open`
  /// gets an error, and the daemon doesn't announce the `coach` capability.
  Off
  /// `claude -p --model haiku …` (stream-json both ways).
  Claude
  /// `GLEAMDRILL_COACH_CMD`, run as `/bin/sh -c "exec <command>"`, as the TUI
  /// runs it.
  Shell(command: String)
}

/// The coach to run, from `GLEAMDRILL_COACH`, `GLEAMDRILL_COACH_CMD` and
/// whether `claude` is on the PATH.
pub fn from_env(
  flag: Result(String, Nil),
  command: Result(String, Nil),
  has_claude: Bool,
) -> Command {
  case flag, command {
    Ok("0"), _ | Ok("off"), _ | Ok("false"), _ -> Off
    _, Ok(cmd) if cmd != "" -> Shell(cmd)
    _, _ if has_claude -> Claude
    _, _ -> Off
  }
}

/// A question's coach lives at most this long (default 1 h): then it is
/// killed, and the TUI opens another if it still wants one.
pub const default_timeout_ms = 3_600_000

/// `GLEAMDRILL_COACH_TIMEOUT_MS` (tests shorten it).
pub fn timeout_from_env(value: Result(String, Nil)) -> Int {
  case result.try(value, int.parse) {
    Ok(ms) if ms > 0 -> ms
    _ -> default_timeout_ms
  }
}

/// What `coach_open` asks for.
pub type Open {
  Open(
    req: String,
    concept: String,
    stem: String,
    session: String,
    /// The TUI's system prompt; none: claude runs without one.
    system: Option(String),
  )
}

/// The question's run id.
pub fn key(open: Open) -> String {
  open.concept <> "/" <> open.stem <> "/" <> open.session
}

/// What the daemon tells a running coach.
pub type Order {
  Turn(text: String, reason: String)
  Close
}

/// The program and its arguments.
pub fn command_line(
  command: Command,
  system: Option(String),
) -> #(String, List(String)) {
  case command {
    Shell(cmd) -> #("/bin/sh", ["-c", "exec " <> cmd])
    Claude | Off -> #(
      "claude",
      list.append(claude_args(), case system {
        Some(prompt) -> ["--system-prompt", prompt]
        None -> []
      }),
    )
  }
}

/// The TUI's `coach.claude_args()` without the prompt.
pub fn claude_args() -> List(String) {
  [
    "-p",
    "--model",
    "haiku",
    "--effort",
    "low",
    "--input-format",
    "stream-json",
    "--output-format",
    "stream-json",
    "--verbose",
    "--tools",
    "",
    "--strict-mcp-config",
    "--setting-sources",
    "",
    "--no-session-persistence",
    "--disable-slash-commands",
  ]
}

fn command_name(command: Command) -> String {
  case command {
    Shell(_) -> "shell"
    Claude | Off -> "claude"
  }
}

// ---------------------------------------------------------------- the work

type Incoming {
  Told(Order)
  Heard(child.Message)
}

/// The coach for one question, as `waggle.start_worker` work: it starts the
/// program in a fresh folder (with `system.txt` there, for a
/// `GLEAMDRILL_COACH_CMD` that wants the prompt) and carries turns and
/// replies until the daemon closes it or the program exits. Every turn and
/// reply goes to `emit` (the run); `write` writes a protocol line. Returns
/// the `coach_closed` event.
pub fn work(
  command: Command,
  open: Open,
  write: fn(String) -> Nil,
) -> fn(Subject(Order), fn(String) -> Result(t, waggle.RunError)) -> String {
  fn(orders, emit) {
    let record = fn(event) {
      case emit(event) {
        Ok(_) -> Nil
        Error(e) ->
          log(
            "couldn't log the coach's event for "
            <> key(open)
            <> ": "
            <> waggle.describe_error(e),
          )
      }
    }
    let started = {
      use dir <- result.try(
        command.temp_dir() |> result.map_error(command.describe_error),
      )
      use _ <- result.try(
        simplifile.write(dir <> "/system.txt", option.unwrap(open.system, ""))
        |> result.map_error(simplifile.describe_error),
      )
      let #(program, args) = command_line(command, open.system)
      child.new(program, args)
      |> child.cwd(dir)
      |> child.start
      |> result.map_error(describe_start_error)
    }
    case started {
      Error(why) -> {
        let why = "couldn't start the coach: " <> why
        write(status_line(open, "error", why))
        closed_event(open, why, True)
      }
      Ok(kid) -> {
        record(opened_event(open, command_name(command)))
        write(status_line(open, "open", ""))
        let selector =
          process.new_selector()
          |> process.select_map(orders, Told)
          |> child.select(kid, Heard)
        serve(open, kid, selector, record, write, "", now_ms())
      }
    }
  }
}

fn describe_start_error(error: child.StartError) -> String {
  case error {
    child.NotFound(program) -> "not found: " <> program
    _ -> child.describe_error(error)
  }
}

fn serve(
  open: Open,
  kid: Child,
  selector: process.Selector(Incoming),
  record: fn(String) -> Nil,
  write: fn(String) -> Nil,
  so_far: String,
  sent_at: Int,
) -> String {
  let next = fn(so_far, sent_at) {
    serve(open, kid, selector, record, write, so_far, sent_at)
  }
  case process.selector_receive_forever(selector) {
    Told(Turn(text:, reason:)) -> {
      record(turn_event(open, text, reason))
      case child.send_line(kid, user_line(text)) {
        True -> next(so_far, now_ms())
        False -> ended(open, kid, write, "its input closed", True)
      }
    }
    Told(Close) -> ended(open, kid, write, "closed", False)
    Heard(child.Line(line)) ->
      case read_line(line, so_far) {
        #(so_far, None) -> next(so_far, sent_at)
        #(so_far, Some(said)) -> {
          record(reply_event(open, said, now_ms() - sent_at))
          write(reply_line(open, said))
          next(so_far, sent_at)
        }
      }
    Heard(child.Exited(status)) ->
      ended(
        open,
        kid,
        write,
        "the coach exited with " <> int.to_string(status),
        True,
      )
  }
}

/// The program is done with: killed, with everything under it (the folder
/// goes when the worker ends), the TUI told, and the `coach_closed` event
/// returned.
fn ended(
  open: Open,
  kid: Child,
  write: fn(String) -> Nil,
  why: String,
  error: Bool,
) -> String {
  child.stop(kid)
  failed(open, why, error, write)
}

/// When the coach ends: the TUI is told, and the event says why. A close or
/// a timeout is not an error; a crash is.
pub fn failed(
  open: Open,
  why: String,
  error: Bool,
  write: fn(String) -> Nil,
) -> String {
  write(status_line(
    open,
    case error {
      True -> "error"
      False -> "closed"
    },
    why,
  ))
  closed_event(open, why, error)
}

// ---------------------------------------------------------------- stream-json

/// What the coach said for one turn: its result text, and whether claude
/// reported an error.
pub type Said {
  Said(text: String, error: Bool)
}

/// A user turn as a stream-json line.
pub fn user_line(text: String) -> String {
  json.object([
    #("type", json.string("user")),
    #(
      "message",
      json.object([
        #("role", json.string("user")),
        #("content", json.string(text)),
      ]),
    ),
  ])
  |> json.to_string
}

type Out {
  Assistant(text: String)
  Result(text: String, error: Bool)
  Other
}

/// Read one stdout line, as the TUI's `coach_ffi.mjs` does: an `assistant`
/// message's text adds to the turn so far; the `result` message ends the
/// turn, its text the result's, or the text so far when it has none.
pub fn read_line(line: String, so_far: String) -> #(String, Option(Said)) {
  case json.parse(string.trim(line), out_decoder()) {
    Ok(Assistant(text)) -> #(so_far <> text, None)
    Ok(Result(text, error)) -> #(
      "",
      Some(Said(
        text: case text {
          "" -> so_far
          text -> text
        },
        error:,
      )),
    )
    Ok(Other) | Error(_) -> #(so_far, None)
  }
}

fn out_decoder() -> Decoder(Out) {
  use kind <- decode.optional_field("type", "", decode.string)
  case kind {
    "assistant" -> {
      use parts <- decode.optional_field(
        "message",
        [],
        decode.optional_field(
          "content",
          [],
          decode.list(
            decode.one_of(
              {
                use kind <- decode.field("type", decode.string)
                use text <- decode.optional_field("text", "", decode.string)
                decode.success(case kind {
                  "text" -> text
                  _ -> ""
                })
              },
              [decode.success("")],
            ),
          ),
          decode.success,
        ),
      )
      decode.success(Assistant(string.concat(parts)))
    }
    "result" -> {
      use text <- decode.optional_field(
        "result",
        "",
        decode.one_of(decode.string, [decode.success("")]),
      )
      use is_error <- decode.optional_field("is_error", False, decode.bool)
      use subtype <- decode.optional_field("subtype", "", decode.string)
      decode.success(Result(text, is_error || subtype != "success"))
    }
    _ -> decode.success(Other)
  }
}

/// The line a reply names, if its text reads as a JSON object with an
/// integer (or numeric string) `line`: for the log and the `coach_reply`
/// line. The TUI reads the reply itself.
pub fn line_of(text: String) -> Option(Int) {
  case string.split_once(text, "{") {
    Error(Nil) -> None
    Ok(#(_, rest)) -> {
      let parts = string.split(rest, "}")
      let object =
        "{" <> string.join(list.take(parts, list.length(parts) - 1), "}") <> "}"
      let line =
        decode.one_of(decode.int, [
          decode.then(decode.string, fn(s) {
            case int.parse(string.trim(s)) {
              Ok(n) -> decode.success(n)
              Error(Nil) -> decode.failure(0, "a line")
            }
          }),
        ])
      json.parse(
        object,
        decode.optional_field(
          "line",
          None,
          decode.optional(line),
          decode.success,
        ),
      )
      |> result.unwrap(None)
    }
  }
}

// ---------------------------------------------------------------- lines

fn about(open: Open) -> List(#(String, Json)) {
  [
    #("req", json.string(open.req)),
    #("concept", json.string(open.concept)),
    #("stem", json.string(open.stem)),
  ]
}

/// `coach_reply` (v1.3): claude's result text as it came, whether it was an
/// error, and the line it names, if any.
pub fn reply_line(open: Open, said: Said) -> String {
  json.object([
    #("type", json.string("coach_reply")),
    ..list.append(about(open), [
      #("text", json.string(said.text)),
      #("error", json.bool(said.error)),
      #("line", json.nullable(line_of(said.text), json.int)),
    ])
  ])
  |> json.to_string
}

/// `coach_status` (v1.3): `open`, `closed` or `error`, and why.
pub fn status_line(open: Open, status: String, message: String) -> String {
  json.object([
    #("type", json.string("coach_status")),
    ..list.append(about(open), [
      #("status", json.string(status)),
      #("message", json.string(message)),
    ])
  ])
  |> json.to_string
}

// ---------------------------------------------------------------- events

/// A coach event: its id and time are waggle's.
fn event(open: Open, kind: String, fields: List(#(String, Json))) {
  json.object([
    #("type", json.string(kind)),
    #("concept", json.string(open.concept)),
    #("stem", json.string(open.stem)),
    #("session", json.string(open.session)),
    #("req", json.string(open.req)),
    ..fields
  ])
  |> json.to_string
}

pub fn opened_event(open: Open, command: String) -> String {
  event(open, "coach_opened", [#("command", json.string(command))])
}

pub fn turn_event(open: Open, text: String, reason: String) -> String {
  event(open, "coach_turn", [
    #("reason", json.string(reason)),
    #("text", json.string(text)),
  ])
}

/// `ms`: how long the reply took after its turn was sent.
pub fn reply_event(open: Open, said: Said, ms: Int) -> String {
  event(open, "coach_reply", [
    #("text", json.string(said.text)),
    #("line", json.nullable(line_of(said.text), json.int)),
    #("error", json.bool(said.error)),
    #("ms", json.int(ms)),
  ])
}

pub fn closed_event(open: Open, why: String, error: Bool) -> String {
  event(open, "coach_closed", [
    #("why", json.string(why)),
    #("error", json.bool(error)),
  ])
}

fn now_ms() -> Int {
  monotonic_time(1000)
}

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Int) -> Int

fn log(text: String) -> Nil {
  serve.log("coachd: " <> text)
}
