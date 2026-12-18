//// The live coach (protocol v1.3): Haiku through the `claude` CLI, kept
//// running for one question and spoken to in stream-json, as the TUI runs
//// it when the daemon is off (`tui/src/gleamdrill_tui/coach.gleam`). The TUI
//// still decides when to speak and what a turn says, and sends the system
//// prompt with `coach_open`, so the prompt lives in one place.
////
//// Each question's coach is `waggle.background_with` work on the question's
//// own run (id `<concept>/<stem>/<session>`, logs in `coachd/coach/`). The
//// work starts the child (`coachd/child`) in a temporary folder, defers
//// killing it and removing the folder with `waggle.defer_cleanup`, and then
//// carries turns to it and replies back. Every turn and every reply is
//// appended to the run (confirmed) before it goes on, so the log holds the
//// question's whole transcript. The work's own result is the `coach_closed`
//// event.

import coachd/child.{type Child}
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

/// A fresh folder for one coach under `tmp`.
pub fn folder(tmp: String) -> String {
  tmp <> "/coachd-coach-" <> int.to_string(unique())
}

// ---------------------------------------------------------------- the work

/// What the work needs from the daemon: where to append the question's
/// events (confirmed), where to write a protocol line, and the clock.
pub type Hooks {
  Hooks(record: fn(String) -> Nil, emit: fn(String) -> Nil, now: fn() -> Int)
}

type Incoming {
  Told(Order)
  Heard(child.Message)
}

/// The coach for one question, run as `waggle.background_with` work: first
/// it hands the daemon the subject it takes orders on, then it starts the
/// child in `dir` (with `system.txt` there, for a `GLEAMDRILL_COACH_CMD`
/// that wants the prompt) and carries turns and replies until the daemon
/// closes it or the child exits. Returns the `coach_closed` event.
pub fn work(
  command: Command,
  open: Open,
  dir: String,
  hand: Subject(Subject(Order)),
  hooks: Hooks,
) -> String {
  let orders = process.new_subject()
  process.send(hand, orders)
  waggle.defer_cleanup(fn() { remove(dir) })
  let started = {
    use _ <- result.try(
      simplifile.create_directory_all(dir)
      |> result.map_error(simplifile.describe_error),
    )
    use _ <- result.try(
      simplifile.write(dir <> "/system.txt", option.unwrap(open.system, ""))
      |> result.map_error(simplifile.describe_error),
    )
    let #(program, args) = command_line(command, open.system)
    child.start(program, args, dir)
  }
  case started {
    Error(why) -> {
      remove(dir)
      let why = "couldn't start the coach: " <> why
      hooks.emit(status_line(open, "error", why))
      closed_event(open, why, True, hooks.now())
    }
    Ok(kid) -> {
      waggle.defer_cleanup(fn() { child.kill_tree(kid) })
      hooks.record(opened_event(open, command_name(command), hooks.now()))
      hooks.emit(status_line(open, "open", ""))
      let selector =
        process.new_selector()
        |> process.select_map(orders, Told)
        |> child.select(kid, Heard)
      serve(open, dir, kid, selector, hooks, "", hooks.now())
    }
  }
}

fn serve(
  open: Open,
  dir: String,
  kid: Child,
  selector: process.Selector(Incoming),
  hooks: Hooks,
  so_far: String,
  sent_at: Int,
) -> String {
  case process.selector_receive_forever(selector) {
    Told(Turn(text:, reason:)) -> {
      hooks.record(turn_event(open, text, reason, hooks.now()))
      case child.send_line(kid, user_line(text)) {
        True -> serve(open, dir, kid, selector, hooks, so_far, hooks.now())
        False -> ended(open, dir, kid, hooks, "its input closed", True, True)
      }
    }
    Told(Close) -> ended(open, dir, kid, hooks, "closed", False, True)
    Heard(child.Line(line)) ->
      case read_line(line, so_far) {
        #(so_far, None) ->
          serve(open, dir, kid, selector, hooks, so_far, sent_at)
        #(so_far, Some(said)) -> {
          let now = hooks.now()
          hooks.record(reply_event(open, said, now - sent_at, now))
          hooks.emit(reply_line(open, said))
          serve(open, dir, kid, selector, hooks, so_far, sent_at)
        }
      }
    Heard(child.Exited(status)) ->
      ended(
        open,
        dir,
        kid,
        hooks,
        "the coach exited with " <> int.to_string(status),
        True,
        // Gone already: its id may be another process's by now.
        False,
      )
    Heard(child.Unrelated) ->
      serve(open, dir, kid, selector, hooks, so_far, sent_at)
  }
}

/// The child is done with: killed (`kill`, when it may still run), its
/// folder removed, the TUI told, and the `coach_closed` event returned.
fn ended(
  open: Open,
  dir: String,
  kid: Child,
  hooks: Hooks,
  why: String,
  error: Bool,
  kill: Bool,
) -> String {
  case kill {
    True -> child.kill_tree(kid)
    False -> Nil
  }
  remove(dir)
  hooks.emit(status_line(
    open,
    case error {
      True -> "error"
      False -> "closed"
    },
    why,
  ))
  closed_event(open, why, error, hooks.now())
}

/// When the work ends without a result (waggle's `on_failure`): the TUI is
/// told, and the event says why. A timeout is a close, not an error; a crash
/// is an error.
pub fn failed(open: Open, why: String, error: Bool, hooks: Hooks) -> String {
  hooks.emit(status_line(
    open,
    case error {
      True -> "error"
      False -> "closed"
    },
    why,
  ))
  closed_event(open, why, error, hooks.now())
}

fn remove(dir: String) -> Nil {
  let _ = simplifile.delete(dir)
  Nil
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

fn event(open: Open, kind: String, at: Int, fields: List(#(String, Json))) {
  json.object([
    #(
      "id",
      json.string(
        "coach-" <> int.to_string(at) <> "-" <> int.to_string(unique()),
      ),
    ),
    #("type", json.string(kind)),
    #("concept", json.string(open.concept)),
    #("stem", json.string(open.stem)),
    #("session", json.string(open.session)),
    #("at", json.int(at)),
    #("req", json.string(open.req)),
    ..fields
  ])
  |> json.to_string
}

pub fn opened_event(open: Open, command: String, at: Int) -> String {
  event(open, "coach_opened", at, [#("command", json.string(command))])
}

pub fn turn_event(open: Open, text: String, reason: String, at: Int) -> String {
  event(open, "coach_turn", at, [
    #("reason", json.string(reason)),
    #("text", json.string(text)),
  ])
}

pub fn reply_event(open: Open, said: Said, ms: Int, at: Int) -> String {
  event(open, "coach_reply", at, [
    #("text", json.string(said.text)),
    #("line", json.nullable(line_of(said.text), json.int)),
    #("error", json.bool(said.error)),
    #("ms", json.int(ms)),
  ])
}

pub fn closed_event(open: Open, why: String, error: Bool, at: Int) -> String {
  event(open, "coach_closed", at, [
    #("why", json.string(why)),
    #("error", json.bool(error)),
  ])
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int
