//// The coach daemon's client: `coachd` (a waggle hive, one run per concept)
//// keeps each concept's score and help level from the events of its
//// sessions. The TUI starts it at the first concept session (or the
//// concepts list), sends it every event, asks it for a concept's state, and
//// carries on without it: while it is off or dead, events go to
//// `coachd/pending.jsonl`, which it reads on its next start.
////
//// The protocol is fixed (coachd protocol v1): one JSON object per line,
//// `append`, `get` and `quit` from here; `ready`, `state`, `followup` and
//// `error` back. v1.2 adds `history` (a concept's score after each rated
//// question, for the concepts screen's sparkline). v1.3 adds the live coach: when the `ready` line lists the
//// `coach` capability, `coach.gleam` runs the coach through the daemon
//// (`coach_open`, `coach_turn`, `coach_close`; `coach_reply` and
//// `coach_status` back). Here: the client's state and the pure rules (when to
//// start, what a line says, what goes where), and thin wrappers over
//// `coachd_ffi.mjs`, which keeps the process.
////
//// `GLEAMDRILL_COACHD=0|off|false` keeps it off. `GLEAMDRILL_COACHD_CMD`
//// runs another command through `/bin/sh -c` (the tests use a fake). By
//// default it is `<repo>/coachd/build/erlang-shipment/entrypoint.sh run`.

import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamdrill_tui/sys

// --- the state ------------------------------------------------------------------

pub type Process {
  NotStarted
  /// Started at `since`, not yet `ready`.
  Starting(id: Int, since: Int)
  Ready(id: Int)
  /// It died or wouldn't start, at `at`.
  Failed(at: Int, reason: String)
  /// Off for good: turned off, nothing to run, or never ready.
  Off(reason: String)
}

/// A concept's state as the daemon keeps it.
pub type State {
  State(
    score: Float,
    /// The level for the next question (nudges don't change it).
    help: Int,
    questions: Int,
    last_e: Option(Float),
    sessions: Int,
    in_session: Bool,
    session_score_start: Float,
    /// The last finished questions, newest first.
    recent: List(Recent),
  )
}

pub type Recent {
  Recent(
    stem: String,
    rating: Option(Int),
    e: Option(Float),
    runs_to_pass: Option(Int),
    asked_hints: Int,
    skipped: Bool,
  )
}

/// v1.2: the concept's score, help level and rated questions after one
/// rated question, at `at` (unix ms): a point of its progress.
pub type Point {
  Point(at: Int, score: Float, help: Int, questions: Int)
}

/// A line from the daemon.
pub type Incoming {
  /// `ready`: the protocol, and what the daemon can do beyond v1 (v1.3:
  /// `history`, `coach`; none from an older daemon).
  Said(protocol: Int, capabilities: List(String))
  StateOf(concept: String, req: Option(String), state: State)
  /// v1.2: the answer to `history`, oldest point first.
  HistoryOf(concept: String, req: Option(String), points: List(Point))
  Followup(req: String, pick: Option(String), ask: Option(String))
  Complained(req: Option(String), message: String)
  /// v1.3: the coach that `coach_open` `req` started answered a turn: its
  /// text as claude gave it, and whether claude reported an error.
  CoachReply(req: String, text: String, error: Bool)
  /// v1.3: that coach is `open`, `closed` (it timed out, or another took its
  /// place) or hit an `error` (it crashed, or couldn't start).
  CoachStatus(req: String, status: String, message: String)
  /// A type this client doesn't know: ignored.
  Unknown
}

pub type Daemon {
  Daemon(
    process: Process,
    /// What runs: `#(program, args)`, as it was when the client was made.
    command: #(String, List(String)),
    /// Deaths in a row: past `max_attempts` it stays down.
    failures: Int,
    /// Events made while it starts, oldest first: sent once it is ready.
    queue: List(String),
    /// The newest state of each concept it has told.
    states: Dict(String, State),
    /// The last request number used.
    req: Int,
    /// What the `ready` line said it can do.
    capabilities: List(String),
    /// The newest `history` of each concept it has told (v1.2), oldest
    /// point first: kept while the app runs, asked again after a session.
    histories: Dict(String, List(Point)),
  )
}

/// Wait this long for `ready`.
pub const ready_ms = 5000

/// Restarts after a death, before it stays down.
pub const max_attempts = 3

/// Wait this long after a death before starting again.
pub const restart_ms = 5000

/// On quitting, how long it has to flush and exit before a SIGTERM.
pub const grace_ms = 2000

pub fn new() -> Daemon {
  case configured() {
    Ok(command) -> blank(NotStarted, command)
    Error(reason) -> blank(Off(reason), #("", []))
  }
}

pub fn blank(process: Process, command: #(String, List(String))) -> Daemon {
  Daemon(
    process:,
    command:,
    failures: 0,
    queue: [],
    states: dict.new(),
    req: 0,
    capabilities: [],
    histories: dict.new(),
  )
}

/// The command to run, or why there is none.
fn configured() -> Result(#(String, List(String)), String) {
  case sys.env("GLEAMDRILL_COACHD") {
    Ok("0") | Ok("off") | Ok("false") -> Error("GLEAMDRILL_COACHD is off")
    _ ->
      case sys.env("GLEAMDRILL_COACHD_CMD") {
        Ok(cmd) -> Ok(#("/bin/sh", ["-c", "exec " <> cmd]))
        Error(Nil) ->
          case default_entrypoint() {
            Ok(path) -> Ok(#(path, ["run"]))
            Error(reason) -> Error(reason)
          }
      }
  }
}

/// `<repo>/coachd/build/erlang-shipment/entrypoint.sh`, if it is built.
pub fn default_entrypoint() -> Result(String, String) {
  case repo_root() {
    "" -> Error("can't find the repository to run coachd from")
    root -> {
      let path = root <> "/coachd/build/erlang-shipment/entrypoint.sh"
      case sys.exists(path) {
        True -> Ok(path)
        False -> Error("coachd isn't built (make coachd)")
      }
    }
  }
}

pub fn is_ready(d: Daemon) -> Bool {
  case d.process {
    Ready(_) -> True
    _ -> False
  }
}

/// Not running and not coming back: off, or dead too often.
pub fn is_off(d: Daemon) -> Bool {
  case d.process {
    Off(_) -> True
    Failed(_, _) -> d.failures >= max_attempts
    _ -> False
  }
}

/// Whether to start it now: never started, or died a while ago and not too
/// often.
pub fn should_start(d: Daemon, now: Int) -> Bool {
  case d.process {
    NotStarted -> True
    Failed(at, _) -> d.failures < max_attempts && now - at >= restart_ms
    Starting(_, _) | Ready(_) | Off(_) -> False
  }
}

/// Started and waiting for `ready` longer than `ready_ms`.
pub fn timed_out(d: Daemon, now: Int) -> Bool {
  case d.process {
    Starting(_, since) -> now - since > ready_ms
    _ -> False
  }
}

/// Where the live coach runs (v1.3): `Ok(Some(id))` through daemon process
/// `id`, which is ready and runs coaches; `Ok(None)` in the TUI's own
/// process (the daemon is off, dead, or older); `Error(Nil)` not yet, as the
/// daemon is starting (it says `ready` or is given up on within `ready_ms`).
pub fn coach_route(d: Daemon) -> Result(Option(Int), Nil) {
  case d.process {
    Ready(id) ->
      case list.contains(d.capabilities, "coach") {
        True -> Ok(Some(id))
        False -> Ok(None)
      }
    Starting(_, _) -> Error(Nil)
    NotStarted | Failed(_, _) | Off(_) -> Ok(None)
  }
}

pub fn state_of(d: Daemon, concept: String) -> Option(State) {
  dict.get(d.states, concept) |> option.from_result
}

/// The concept's progress as last told, oldest first; None when it never
/// said (it is off, older than v1.2, or hasn't answered yet).
pub fn history_of(d: Daemon, concept: String) -> Option(List(Point)) {
  dict.get(d.histories, concept) |> option.from_result
}

// --- the lines ------------------------------------------------------------------

/// An event: the fields every event has, then its own.
///
/// Floats are written apart, always with a decimal point (`1.0`, not the
/// `1` JavaScript writes), so a decoder that wants a float gets one.
pub fn event(
  id id: String,
  concept concept: String,
  session session: String,
  at at: Int,
  kind kind: String,
  fields fields: List(#(String, Json)),
  floats floats: List(#(String, Float)),
) -> String {
  let text =
    json.object([
      #("id", json.string(id)),
      #("concept", json.string(concept)),
      #("session", json.string(session)),
      #("at", json.int(at)),
      #("type", json.string(kind)),
      ..fields
    ])
    |> json.to_string
  list.fold(floats, text, fn(text, pair) {
    string.drop_end(text, 1)
    <> ","
    <> json.to_string(json.string(pair.0))
    <> ":"
    <> float.to_string(pair.1)
    <> "}"
  })
}

/// The `append` line for an event already written out.
pub fn append_line(event: String) -> String {
  "{\"op\":\"append\",\"event\":" <> event <> "}"
}

pub fn get_line(req: String, concept: String) -> String {
  json.object([
    #("op", json.string("get")),
    #("req", json.string(req)),
    #("concept", json.string(concept)),
  ])
  |> json.to_string
}

/// The `history` request (v1.2): the concept's progress, point by point.
pub fn history_line(req: String, concept: String) -> String {
  json.object([
    #("op", json.string("history")),
    #("req", json.string(req)),
    #("concept", json.string(concept)),
  ])
  |> json.to_string
}

/// A line from the daemon. One that doesn't read is `Unknown`, never an
/// error: the daemon may say more than this client knows.
pub fn parse(line: String) -> Incoming {
  json.parse(line, incoming_decoder()) |> result.unwrap(Unknown)
}

fn incoming_decoder() -> Decoder(Incoming) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "ready" -> {
      use protocol <- decode.optional_field("protocol", 1, decode.int)
      use capabilities <- decode.optional_field(
        "capabilities",
        [],
        decode.one_of(decode.list(decode.string), [decode.success([])]),
      )
      decode.success(Said(protocol, capabilities))
    }
    "coach_reply" -> {
      use req <- decode.field("req", decode.string)
      use text <- decode.optional_field("text", "", decode.string)
      use error <- decode.optional_field("error", False, decode.bool)
      decode.success(CoachReply(req, text, error))
    }
    "coach_status" -> {
      use req <- decode.field("req", decode.string)
      use status <- decode.optional_field("status", "", decode.string)
      use message <- decode.optional_field("message", "", decode.string)
      decode.success(CoachStatus(req, status, message))
    }
    "state" -> {
      use concept <- decode.field("concept", decode.string)
      use req <- decode.optional_field(
        "req",
        None,
        decode.optional(decode.string),
      )
      use state <- decode.field("state", state_decoder())
      decode.success(StateOf(concept, req, state))
    }
    "history" -> {
      use concept <- decode.field("concept", decode.string)
      use req <- decode.optional_field(
        "req",
        None,
        decode.optional(decode.string),
      )
      use points <- decode.optional_field(
        "points",
        [],
        decode.list(point_decoder()),
      )
      decode.success(HistoryOf(concept, req, points))
    }
    "followup" -> {
      use req <- decode.optional_field("req", "", decode.string)
      use pick <- decode.optional_field(
        "pick",
        None,
        decode.optional(decode.string),
      )
      use ask <- decode.optional_field(
        "ask",
        None,
        decode.optional(decode.string),
      )
      decode.success(Followup(req, pick, ask))
    }
    "error" -> {
      use req <- decode.optional_field(
        "req",
        None,
        decode.optional(decode.string),
      )
      use message <- decode.optional_field("message", "", decode.string)
      decode.success(Complained(req, message))
    }
    _ -> decode.success(Unknown)
  }
}

fn number() -> Decoder(Float) {
  decode.one_of(decode.float, [decode.int |> decode.map(int.to_float)])
}

pub fn state_decoder() -> Decoder(State) {
  use score <- decode.optional_field("score", 0.0, number())
  use help <- decode.optional_field("help", 10, decode.int)
  use questions <- decode.optional_field("questions", 0, decode.int)
  use last_e <- decode.optional_field("last_e", None, decode.optional(number()))
  use sessions <- decode.optional_field("sessions", 0, decode.int)
  use in_session <- decode.optional_field("in_session", False, decode.bool)
  use session_score_start <- decode.optional_field(
    "session_score_start",
    score,
    number(),
  )
  use recent <- decode.optional_field(
    "recent",
    [],
    decode.list(recent_decoder()),
  )
  decode.success(State(
    score:,
    help:,
    questions:,
    last_e:,
    sessions:,
    in_session:,
    session_score_start:,
    recent:,
  ))
}

fn point_decoder() -> Decoder(Point) {
  use at <- decode.optional_field("at", 0, decode.int)
  use score <- decode.optional_field("score", 0.0, number())
  use help <- decode.optional_field("help", 10, decode.int)
  use questions <- decode.optional_field("questions", 0, decode.int)
  decode.success(Point(at:, score:, help:, questions:))
}

fn recent_decoder() -> Decoder(Recent) {
  use stem <- decode.optional_field("stem", "", decode.string)
  use rating <- decode.optional_field(
    "rating",
    None,
    decode.optional(decode.int),
  )
  use e <- decode.optional_field("e", None, decode.optional(number()))
  use runs_to_pass <- decode.optional_field(
    "runs_to_pass",
    None,
    decode.optional(decode.int),
  )
  use asked_hints <- decode.optional_field("asked_hints", 0, decode.int)
  use skipped <- decode.optional_field("skipped", False, decode.bool)
  decode.success(Recent(
    stem:,
    rating:,
    e:,
    runs_to_pass:,
    asked_hints:,
    skipped:,
  ))
}

// --- what a state says ------------------------------------------------------------

/// The concept's score as a percentage: `42%`.
pub fn percent(score: Float) -> String {
  int.to_string(float.round(float.clamp(score, 0.0, 1.0) *. 100.0)) <> "%"
}

/// The concepts list's words for a concept: `42% · help 6`, or `—` with no
/// state.
pub fn row_text(state: Option(State)) -> String {
  case state {
    Some(s) -> percent(s.score) <> " · help " <> int.to_string(s.help)
    None -> "—"
  }
}

/// This session's finished questions, newest first, given the stems they
/// had: their evidence, where the daemon's newest `recent` entries are these
/// questions in this order. Error when they aren't (yet).
pub fn evidence(
  state: State,
  stems: List(String),
) -> Result(List(Recent), Nil) {
  let n = list.length(stems)
  let newest = list.take(state.recent, n)
  case
    list.length(newest) == n
    && list.all(list.zip(newest, stems), fn(pair) { { pair.0 }.stem == pair.1 })
  {
    True -> Ok(newest)
    False -> Error(Nil)
  }
}

// --- the process ------------------------------------------------------------------

@external(javascript, "./coachd_ffi.mjs", "start")
fn start_ffi(
  program: String,
  args: List(String),
  cwd: String,
  on_line: fn(Int, String) -> Nil,
  on_exit: fn(Int, Int, String) -> Nil,
) -> Result(Int, String)

/// Starts it in `cwd`. Each stdout line comes to `on_line(id, line)`; its end
/// to `on_exit(id, code, stderr)`.
pub fn start(
  d: Daemon,
  cwd: String,
  on_line: fn(Int, String) -> Nil,
  on_exit: fn(Int, Int, String) -> Nil,
) -> Result(Int, String) {
  case d.command {
    #("", _) -> Error("no command to run")
    #(program, args) -> start_ffi(program, args, cwd, on_line, on_exit)
  }
}

@external(javascript, "./coachd_ffi.mjs", "send")
pub fn send(id: Int, line: String) -> Bool

@external(javascript, "./coachd_ffi.mjs", "stop")
fn stop_ffi(id: Int, grace_ms: Int) -> Nil

/// Tells it to quit and lets it flush; a SIGTERM if it hasn't in `grace_ms`.
pub fn stop(id: Int) -> Nil {
  stop_ffi(id, grace_ms)
}

@external(javascript, "./coachd_ffi.mjs", "kill")
pub fn kill(id: Int) -> Nil

@external(javascript, "./coachd_ffi.mjs", "appendLine")
fn append_to(file: String, line: String) -> Nil

@external(javascript, "./coachd_ffi.mjs", "repoRoot")
pub fn repo_root() -> String

/// `$XDG_DATA_HOME/gleamdrill/coachd/pending.jsonl`: events made while the
/// daemon was off or dead, one per line, read on its next start.
pub fn pending_path() -> String {
  sys.data_dir() <> "/coachd/pending.jsonl"
}

/// An event kept for the daemon's next start.
pub fn keep(event: String) -> Nil {
  append_to(pending_path(), event)
}

// --- what the client does ---------------------------------------------------------

/// Sends an event, or keeps it: queued while the daemon starts, in
/// `pending.jsonl` while it is off or dead.
pub fn emit(d: Daemon, line: String, now: Int) -> Daemon {
  case d.process {
    Ready(id) ->
      case send(id, append_line(line)) {
        True -> d
        False -> {
          keep(line)
          died(d, id, "its input closed", now)
        }
      }
    Starting(_, _) -> Daemon(..d, queue: list.append(d.queue, [line]))
    NotStarted | Failed(_, _) | Off(_) -> {
      keep(line)
      d
    }
  }
}

/// It said `ready`, able to do `capabilities`: what was queued goes, in
/// order.
pub fn readied(d: Daemon, id: Int, capabilities: List(String)) -> Daemon {
  case d.process {
    Starting(current, _) if current == id -> {
      let d = Daemon(..d, process: Ready(id), failures: 0, capabilities:)
      list.fold(d.queue, Daemon(..d, queue: []), fn(d, line) {
        case d.process {
          Ready(id) ->
            case send(id, append_line(line)) {
              True -> d
              False -> {
                keep(line)
                d
              }
            }
          _ -> {
            keep(line)
            d
          }
        }
      })
    }
    _ -> d
  }
}

/// Process `id` ended (or stopped taking input): what was queued is kept,
/// and it may be started again after `restart_ms`.
pub fn died(d: Daemon, id: Int, reason: String, now: Int) -> Daemon {
  case d.process {
    Starting(current, _) | Ready(current) if current == id -> {
      list.each(d.queue, keep)
      Daemon(
        ..d,
        process: Failed(now, reason),
        failures: d.failures + 1,
        queue: [],
      )
    }
    _ -> d
  }
}

/// Never said `ready` in time: it is stopped, and stays off.
pub fn gave_up(d: Daemon) -> Daemon {
  case d.process {
    Starting(id, _) -> {
      kill(id)
      list.each(d.queue, keep)
      Daemon(..d, process: Off("no ready in 5 s"), queue: [])
    }
    _ -> d
  }
}

/// Asks for a concept's state; the answer comes as a `state` line.
pub fn get(d: Daemon, concept: String) -> Daemon {
  case d.process {
    Ready(id) -> {
      let req = d.req + 1
      let _ = send(id, get_line("r" <> int.to_string(req), concept))
      Daemon(..d, req:)
    }
    _ -> d
  }
}

/// Asks for a concept's progress (v1.2), when the daemon is up and says it
/// keeps it; the answer comes as a `history` line.
pub fn ask_history(d: Daemon, concept: String) -> Daemon {
  case d.process {
    Ready(id) ->
      case list.contains(d.capabilities, "history") {
        True -> {
          let req = d.req + 1
          let _ = send(id, history_line("r" <> int.to_string(req), concept))
          Daemon(..d, req:)
        }
        False -> d
      }
    _ -> d
  }
}

/// A follow-up the daemon may pick from: its id, kind and authored ask.
pub type Eligible {
  Eligible(id: String, kind: String, ask: String)
}

/// The `offer_followup` line (protocol v1.1): the eligible follow-ups as
/// objects, the code, the reference variants with their complexities, the
/// help level and the score (a float, written with its decimal point).
pub fn offer_line(
  req req: String,
  concept concept: String,
  stem stem: String,
  eligible eligible: List(Eligible),
  code code: String,
  variants variants: List(#(String, String)),
  help help: Int,
  score score: Float,
) -> String {
  let text =
    json.object([
      #("op", json.string("offer_followup")),
      #("req", json.string(req)),
      #("concept", json.string(concept)),
      #("stem", json.string(stem)),
      #(
        "eligible",
        json.array(eligible, fn(e) {
          json.object([
            #("id", json.string(e.id)),
            #("kind", json.string(e.kind)),
            #("ask", json.string(e.ask)),
          ])
        }),
      ),
      #("code", json.string(code)),
      #(
        "variants",
        json.array(variants, fn(v) {
          json.object([
            #("label", json.string(v.0)),
            #("complexity", json.string(v.1)),
          ])
        }),
      ),
      #("help", json.int(help)),
    ])
    |> json.to_string
  string.drop_end(text, 1) <> ",\"score\":" <> float.to_string(score) <> "}"
}

/// Asks the daemon which follow-up to offer: the request's id, to match
/// its `followup` line, or Error when it isn't up (the default pick then).
pub fn offer(
  d: Daemon,
  line: fn(String) -> String,
) -> Result(#(Daemon, String), Nil) {
  case d.process {
    Ready(id) -> {
      let req = d.req + 1
      let key = "r" <> int.to_string(req)
      let _ = send(id, line(key))
      Ok(#(Daemon(..d, req:), key))
    }
    _ -> Error(Nil)
  }
}

// --- the live coach (v1.3) ---------------------------------------------------------

/// `coach_open`: start the question's coach, with the TUI's system prompt.
pub fn coach_open_line(
  req req: String,
  concept concept: String,
  stem stem: String,
  session session: String,
  system system: String,
) -> String {
  json.object([
    #("op", json.string("coach_open")),
    #("req", json.string(req)),
    #("concept", json.string(concept)),
    #("stem", json.string(stem)),
    #("session", json.string(session)),
    #("system", json.string(system)),
  ])
  |> json.to_string
}

/// `coach_turn`: one turn for coach `req`, and why it is sent.
pub fn coach_turn_line(
  req req: String,
  concept concept: String,
  stem stem: String,
  text text: String,
  reason reason: String,
) -> String {
  json.object([
    #("op", json.string("coach_turn")),
    #("req", json.string(req)),
    #("concept", json.string(concept)),
    #("stem", json.string(stem)),
    #("text", json.string(text)),
    #("reason", json.string(reason)),
  ])
  |> json.to_string
}

/// `coach_close`: stop coach `req`.
pub fn coach_close_line(
  req req: String,
  concept concept: String,
  stem stem: String,
) -> String {
  json.object([
    #("op", json.string("coach_close")),
    #("req", json.string(req)),
    #("concept", json.string(concept)),
    #("stem", json.string(stem)),
  ])
  |> json.to_string
}

/// A state came: kept as the concept's newest.
pub fn heard(d: Daemon, concept: String, state: State) -> Daemon {
  Daemon(..d, states: dict.insert(d.states, concept, state))
}

/// A history came: kept as the concept's newest.
pub fn heard_history(
  d: Daemon,
  concept: String,
  points: List(Point),
) -> Daemon {
  Daemon(..d, histories: dict.insert(d.histories, concept, points))
}

/// Up to `width` cells of the scores' sparkline, newest on the right, one
/// cell per point (the newest `width` of them): `▁` for 0 to `█` for 1, so
/// a score of 0 still shows. "" with no points.
pub fn sparkline(points: List(Point), width: Int) -> String {
  let n = list.length(points)
  list.drop(points, int.max(0, n - width))
  |> list.map(fn(p) {
    let level = float.round(float.clamp(p.score, 0.0, 1.0) *. 7.0)
    case level {
      0 -> "▁"
      1 -> "▂"
      2 -> "▃"
      3 -> "▄"
      4 -> "▅"
      5 -> "▆"
      6 -> "▇"
      _ -> "█"
    }
  })
  |> string.concat
}

/// On quitting: it is told to quit, with anything still queued sent first
/// (it reads them once it is up).
pub fn quit(d: Daemon) -> Daemon {
  case d.process {
    Starting(id, _) -> {
      list.each(d.queue, fn(line) { send(id, append_line(line)) })
      stop(id)
      Daemon(..d, process: Off("quit"), queue: [])
    }
    Ready(id) -> {
      stop(id)
      Daemon(..d, process: Off("quit"))
    }
    _ -> Daemon(..d, process: Off("quit"))
  }
}
