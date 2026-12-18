//// The daemon: a waggle hive with one run per concept, a projection over
//// every run, and the op handling that `coachd.main` drives from stdin.
//// Everything that writes goes through `emit`, one line at a time, so a test
//// can drive the daemon without a terminal.
////
//// - `append` folds an event into its concept's run (the log is the truth),
////   under the event's own id: waggle drops an id it already has, so a
////   resent event counts once.
//// - The projection (`hive.project`) gets every applied event, once, in
////   order, across crashes and idle stops. For each it writes the
////   unprompted `state` line and rewrites `memory/<concept>.md`, and
////   `memory/index.md` when the concept's row in it changed. Never `apply`:
////   it is pure. At start-up it reads every log (no run started) to build
////   the index; those events write nothing else.
//// - A run that crashes is restarted by the hive and replays its log; one that
////   idles for a minute stops and is woken by the next op.
//// - `offer_followup` asks the judge as waggle background work on the
////   concept's run, so stdin keeps being read; its answer lands in the log
////   as an event, and the projection writes the `followup` reply from it.
//// - `history` reads a concept's log, and starts no run.
//// - v1.3: `coach_open` starts a question's live coach (`coachd/coach`) as
////   waggle worker on the question's own run, in a second hive
////   (`coachd/coach/`, id `<concept>/<stem>/<session>`); `coach_turn` and
////   `coach_close` reach it by message. Its turns and replies are appended
////   to that run, and its `coach_reply` and `coach_status` lines written by
////   the work. One live coach per question.

import coachd/coach as live
import coachd/event
import coachd/followup
import coachd/history
import coachd/index
import coachd/judge.{type Judge}
import coachd/memory
import coachd/protocol
import coachd/state.{type State}
import coachd/store
import coachd/transcript.{type Transcript}
import envoy
import gleam/dict.{type Dict}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import waggle.{type Logged, type Worker}
import waggle/hive.{type Hive, type Projection}
import waggle/serve

/// Where the daemon keeps its files, and its judge.
pub type Config {
  Config(
    runs_dir: String,
    pending_file: String,
    memory_dir: String,
    judge: Judge,
    judge_timeout_ms: Int,
    /// The coaches' runs: one log per question.
    coach_dir: String,
    coach: live.Command,
    coach_timeout_ms: Int,
  )
}

/// Files under `$XDG_DATA_HOME/gleamdrill` (default `~/.local/share`); the
/// judge from `GLEAMDRILL_JUDGE`, `GLEAMDRILL_JUDGE_CMD` and
/// `GLEAMDRILL_JUDGE_TIMEOUT_MS`. The judge's and the coach's temporary
/// folders go under `$TMPDIR` (default `/tmp`).
pub fn config_from_env() -> Config {
  let data_home = case envoy.get("XDG_DATA_HOME") {
    Ok(dir) if dir != "" -> dir
    _ -> result.unwrap(envoy.get("HOME"), ".") <> "/.local/share"
  }
  Config(
    ..config_in(data_home <> "/gleamdrill"),
    judge: judge.from_env(
      envoy.get("GLEAMDRILL_JUDGE"),
      envoy.get("GLEAMDRILL_JUDGE_CMD"),
    ),
    judge_timeout_ms: judge.timeout_from_env(envoy.get(
      "GLEAMDRILL_JUDGE_TIMEOUT_MS",
    )),
    coach: live.from_env(
      envoy.get("GLEAMDRILL_COACH"),
      envoy.get("GLEAMDRILL_COACH_CMD"),
      on_path("claude"),
    ),
    coach_timeout_ms: live.timeout_from_env(envoy.get(
      "GLEAMDRILL_COACH_TIMEOUT_MS",
    )),
  )
}

/// The layout under one root folder (`<data home>/gleamdrill`), judge and
/// coach off.
pub fn config_in(root: String) -> Config {
  Config(
    runs_dir: root <> "/coachd/runs",
    coach_dir: root <> "/coachd/coach",
    coach: live.Off,
    coach_timeout_ms: live.default_timeout_ms,
    pending_file: root <> "/coachd/pending.jsonl",
    memory_dir: root <> "/memory",
    judge: judge.Off,
    judge_timeout_ms: followup.judge_limit_ms,
  )
}

pub type Coach =
  Hive(String, State, String)

/// The coaches' hive: one run per question, its transcript the state.
pub type Coaches =
  Hive(String, Transcript, String)

/// A question's coach that may still be running.
type Live {
  Live(open: live.Open, key: String, worker: Worker(live.Order))
}

pub opaque type Daemon {
  Daemon(
    config: Config,
    hive: Coach,
    /// Every concept's row in `memory/index.md`, kept up to date with the
    /// state lines and memory pages it writes.
    scribe: Projection(Dict(String, index.Row)),
    emit: fn(String) -> Nil,
    coaches: Coaches,
    /// Coaches opened and not closed, newest first.
    live: List(Live),
    /// Coaches told to close, which may still be closing.
    closing: List(Worker(live.Order)),
  )
}

/// How many times an append is tried on a run that died or didn't answer
/// (each try under the event's id, so it counts once), and how long each
/// try waits.
const append_retries = 10

const append_timeout_ms = 5000

/// How long a `get` or a flush waits for the projection.
const flush_ms = 10_000

/// Start both hives and the projection, and write `memory/index.md` from
/// every log. `emit` writes one protocol line.
pub fn start(
  config: Config,
  emit: fn(String) -> Nil,
) -> Result(Daemon, waggle.RunError) {
  let logs = store.logs(config.runs_dir, event.legacy())
  use coach <- result.try(
    hive.new_logged(logs, state.init, state.apply_logged) |> hive.start,
  )
  use coaches <- result.try(
    hive.new_logged(
      transcript.logs(config.coach_dir),
      transcript.init,
      transcript.apply_logged,
    )
    |> hive.start,
  )
  // How far each log went before this daemon: the projection reads those
  // events to build the index, and writes nothing else for them.
  let known = case store.ids(config.runs_dir) {
    Ok(ids) -> ids
    Error(why) -> {
      log("couldn't list the logs for memory/index.md: " <> why)
      []
    }
  }
  let before =
    list.fold(known, dict.new(), fn(before, concept) {
      case waggle.read(logs(concept)) {
        Ok(events) ->
          dict.insert(
            before,
            concept,
            list.last(events) |> result.map(fn(e) { e.n }) |> result.unwrap(0),
          )
        Error(_) -> before
      }
    })
  use scribe <- result.map(hive.project(
    coach,
    ids: fn() { Ok(known) },
    init: dict.new(),
    handle: scribe(config, emit, before),
  ))
  case hive.caught_up(scribe, 30_000) {
    Ok(rows) -> write_index(config.memory_dir, dict.values(rows))
    Error(e) ->
      log(
        "couldn't read the logs for memory/index.md: "
        <> waggle.describe_error(e),
      )
  }
  Daemon(config:, hive: coach, scribe:, emit:, coaches:, live: [], closing: [])
}

/// What the `ready` line announces: `history` always, `coach` when a coach
/// can be run.
pub fn capabilities(daemon: Daemon) -> List(String) {
  case daemon.config.coach {
    live.Off -> ["history"]
    _ -> ["history", "coach"]
  }
}

/// The coaches' hive, for tests.
pub fn coaches(daemon: Daemon) -> Coaches {
  daemon.coaches
}

/// The hive, for tests that kill a run.
pub fn coach(daemon: Daemon) -> Coach {
  daemon.hive
}

/// Handle one line from stdin. `False` means quit: the daemon has flushed
/// and the caller should exit.
pub fn handle_line(daemon: Daemon, line: String) -> #(Daemon, Bool) {
  case protocol.parse(line) {
    protocol.Blank -> #(daemon, True)
    protocol.Invalid(req:, message:) -> {
      daemon.emit(protocol.error_line(req, message))
      #(daemon, True)
    }
    protocol.Append(concept:, id:, event:) -> {
      append(daemon, concept, id, event)
      #(daemon, True)
    }
    protocol.Get(req:, concept:) -> {
      // The state lines of events appended before the get come before its
      // reply.
      flush(daemon)
      case hive.get(daemon.hive, concept) {
        Ok(state) -> daemon.emit(protocol.state_line(concept, req, state))
        Error(e) ->
          daemon.emit(protocol.error_line(
            req,
            "couldn't read " <> concept <> ": " <> describe(e),
          ))
      }
      #(daemon, True)
    }
    protocol.History(req:, concept:) -> {
      // Read from the log, which every confirmed append has reached.
      case hive.events(daemon.hive, concept) {
        Ok(events) -> {
          let points = history.points(events, concept, state.apply_logged)
          daemon.emit(protocol.history_line(concept, req, points))
        }
        Error(e) ->
          daemon.emit(protocol.error_line(
            req,
            "couldn't read the log of "
              <> concept
              <> ": "
              <> waggle.describe_log_error(e),
          ))
      }
      #(daemon, True)
    }
    protocol.OfferFollowup(request) -> {
      case daemon.config.judge, request.eligible {
        judge.Off, _ | _, [] ->
          daemon.emit(protocol.followup_line(followup.default(request)))
        _, _ -> ask_judge(daemon, request)
      }
      #(daemon, True)
    }
    protocol.CoachOpen(open) -> #(open_coach(daemon, open), True)
    protocol.CoachTurn(req:, concept:, stem:, text:, reason:) -> {
      let daemon = prune(daemon)
      case find_live(daemon, req, concept, stem) {
        Ok(coach) -> waggle.send(coach.worker, live.Turn(text:, reason:))
        Error(Nil) ->
          daemon.emit(live.status_line(
            live.Open(
              req: option.unwrap(req, ""),
              concept:,
              stem:,
              session: "",
              system: None,
            ),
            "error",
            "no coach is open for " <> concept <> "/" <> stem,
          ))
      }
      #(daemon, True)
    }
    protocol.CoachClose(req:, concept:, stem:) -> {
      let daemon = prune(daemon)
      case find_live(daemon, req, concept, stem) {
        Ok(coach) -> #(close_live(daemon, coach), True)
        Error(Nil) -> #(daemon, True)
      }
    }
    protocol.Quit -> {
      shutdown(daemon)
      #(daemon, False)
    }
  }
}

/// Before exiting (`quit` or the end of stdin): coaches told to close finish
/// closing; every other coach and every judge still running is stopped (its
/// program and every process under it killed, its folder removed; nothing
/// is logged for it, and an offer gets no reply); and everything owed is
/// written.
pub fn shutdown(daemon: Daemon) -> Nil {
  list.each(daemon.closing, fn(worker) {
    let _ = waggle.await(waggle.work(worker), 3000)
    Nil
  })
  hive.stop(daemon.coaches)
  flush(daemon)
  hive.stop(daemon.hive)
}

/// Every applied event has had its state line written and its memory page
/// rewritten. Logs are synced on every append, so nothing else is pending.
pub fn flush(daemon: Daemon) -> Nil {
  case hive.caught_up(daemon.scribe, flush_ms) {
    Ok(_) -> Nil
    Error(e) -> log("flush: " <> waggle.describe_error(e))
  }
}

/// Append each line of the pending file (events the TUI kept while the
/// daemon was off), then empty it. A line already in a log is dropped by
/// its id, so a replay twice is harmless.
pub fn replay_pending(daemon: Daemon) -> Daemon {
  let file = daemon.config.pending_file
  case simplifile.read(file) {
    Error(_) -> daemon
    Ok(text) -> {
      string.split(text, "\n")
      |> list.map(string.trim)
      |> list.filter(fn(line) { line != "" })
      |> list.each(fn(line) {
        case json.parse(line, protocol.routing_decoder()) {
          Ok(#(concept, id)) -> append(daemon, concept, id, line)
          Error(_) ->
            log("pending.jsonl: skipped a line that isn't an event: " <> line)
        }
      })
      // Every pending event is in a synced log before the file is emptied.
      flush(daemon)
      case simplifile.write(file, "") {
        Ok(Nil) -> Nil
        Error(e) ->
          log("couldn't empty " <> file <> ": " <> simplifile.describe_error(e))
      }
      daemon
    }
  }
}

/// Append an event under its own id: `hive.append_with` returns once the
/// event is in the log and the state, and tries again on the run that
/// replaced one that died. A try, or a resend from the TUI, that finds the
/// id in the log already is dropped, so the event counts once.
fn append(daemon: Daemon, concept: String, id: String, event: String) -> Nil {
  case
    hive.append_with(
      daemon.hive,
      concept,
      event,
      event_id: id,
      retries: append_retries,
      timeout: append_timeout_ms,
    )
  {
    Ok(_) -> Nil
    Error(e) -> {
      let message =
        "couldn't append " <> id <> " to " <> concept <> ": " <> describe(e)
      log(message)
      daemon.emit(protocol.error_line(None, message))
    }
  }
}

fn describe(error: waggle.RunError) -> String {
  case error {
    waggle.RunDown(reason) -> "the run went down (" <> reason <> ")"
    waggle.NoReply -> "the run didn't answer in time"
    _ -> waggle.describe_error(error)
  }
}

// ---------------------------------------------------------------- judge

/// Ask the judge as `waggle.background_with` work on the concept's run, so
/// stdin keeps being read. Its answer lands in the log as an event (an
/// accepted answer as `judge_said`; anything else, the time limit included,
/// as `judge_failed`), and the projection writes the `followup` reply from
/// that event. If the run can't be had, the default answers at once.
fn ask_judge(daemon: Daemon, request: followup.Request) -> Nil {
  let woken = case request.concept {
    "" -> Error("the offer has no concept")
    concept ->
      hive.wake(daemon.hive, concept) |> result.map_error(waggle.describe_error)
  }
  case woken {
    Error(why) -> {
      log("judge not asked (" <> why <> "); the default answers")
      daemon.emit(protocol.followup_line(followup.default(request)))
    }
    Ok(run) -> {
      let config = daemon.config
      let started = now_ms()
      let _work =
        waggle.background_with(
          run,
          fn() { judge_work(config, request, started) },
          waggle.options()
            |> waggle.timeout(config.judge_timeout_ms)
            |> waggle.on_failure(fn(failure) {
              let why = case failure {
                waggle.TimedOut | waggle.ReplyTimedOut -> "timed out"
                waggle.Crashed(reason) -> "crashed: " <> reason
              }
              judge_failed(request, why, started)
            }),
        )
      Nil
    }
  }
}

/// The judge's work: ask it, and return the event its answer lands as.
fn judge_work(
  config: Config,
  request: followup.Request,
  started: Int,
) -> String {
  let page = case
    simplifile.read(memory.path(config.memory_dir, request.concept))
  {
    Ok(page) -> page
    Error(_) -> ""
  }
  case judge.ask(config.judge, request, page) {
    Ok(verdict) -> {
      log(
        "judge answered "
        <> option.unwrap(request.req, "-")
        <> " in "
        <> int.to_string(now_ms() - started)
        <> " ms: pick "
        <> option.unwrap(verdict.pick, "null"),
      )
      judge.said_event(request, verdict)
    }
    Error(why) -> judge_failed(request, why, started)
  }
}

fn judge_failed(
  request: followup.Request,
  why: String,
  started: Int,
) -> String {
  log(
    "judge failed for "
    <> option.unwrap(request.req, "-")
    <> " after "
    <> int.to_string(now_ms() - started)
    <> " ms ("
    <> why
    <> "); the default answers",
  )
  judge.failed_event(request, why)
}

/// For how long the judge took, in a log line.
fn now_ms() -> Int {
  monotonic_time(1000)
}

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Int) -> Int

// ---------------------------------------------------------------- the coach

/// Start the question's coach as a waggle worker on the question's run. A
/// coach still open for the same question is closed first, so there is at
/// most one per question.
fn open_coach(daemon: Daemon, open: live.Open) -> Daemon {
  let daemon = prune(daemon)
  let key = live.key(open)
  let daemon =
    list.fold(daemon.live, daemon, fn(daemon, coach) {
      case coach.key == key {
        True -> close_live(daemon, coach)
        False -> daemon
      }
    })
  let config = daemon.config
  let fail = fn(why) {
    log("coach " <> open.req <> " for " <> key <> " not started: " <> why)
    daemon.emit(live.status_line(open, "error", why))
    daemon
  }
  case config.coach, hive.wake(daemon.coaches, key) {
    live.Off, _ -> fail("the coach is off in coachd")
    _, Error(e) ->
      fail("couldn't start the question's run: " <> waggle.describe_error(e))
    command, Ok(run) -> {
      let emit = daemon.emit
      let worker =
        waggle.start_worker(
          run,
          live.work(command, open, emit),
          waggle.options()
            |> waggle.timeout(config.coach_timeout_ms)
            |> waggle.on_failure(fn(failure) {
              case failure {
                waggle.TimedOut ->
                  live.failed(
                    open,
                    "timed out after "
                      <> int.to_string(config.coach_timeout_ms)
                      <> " ms",
                    False,
                    emit,
                  )
                // No reply_timeout is set, so this doesn't happen.
                waggle.ReplyTimedOut ->
                  live.failed(open, "no reply in time", True, emit)
                waggle.Crashed(reason) ->
                  live.failed(open, "crashed: " <> reason, True, emit)
              }
            }),
        )
      Daemon(..daemon, live: [Live(open:, key:, worker:), ..daemon.live])
    }
  }
}

/// Tell a coach to close (it kills its program, logs why and says so) and
/// forget it; `shutdown` waits for the ones still closing.
fn close_live(daemon: Daemon, coach: Live) -> Daemon {
  waggle.send(coach.worker, live.Close)
  Daemon(
    ..daemon,
    live: list.filter(daemon.live, fn(c) { c != coach }),
    closing: [coach.worker, ..daemon.closing],
  )
}

/// The open coach a turn or a close is for: by the open's `req`, else the
/// newest for the concept and stem.
fn find_live(
  daemon: Daemon,
  req: Option(String),
  concept: String,
  stem: String,
) -> Result(Live, Nil) {
  list.find(daemon.live, fn(coach) {
    case req {
      Some(req) -> coach.open.req == req
      None -> coach.open.concept == concept && coach.open.stem == stem
    }
  })
}

/// Forget coaches that have ended (closed, exited, timed out).
fn prune(daemon: Daemon) -> Daemon {
  Daemon(
    ..daemon,
    live: list.filter(daemon.live, fn(coach) { running(coach.worker) }),
    closing: list.filter(daemon.closing, running),
  )
}

fn running(worker: Worker(msg)) -> Bool {
  waggle.await(waggle.work(worker), 0) == Error(Nil)
}

@external(erlang, "coachd_ffi", "on_path")
fn on_path(program: String) -> Bool

// ---------------------------------------------------------------- scribe

/// The projection's `handle`: every event of every concept, once, in log
/// order. An event in a log before this daemon started (`before`, the last
/// `n` of each log then) only builds its concept's index row. A newer one
/// writes the state line, the memory page and the index (when its row
/// changed) if `apply` acts on it, and the `followup` reply if it is a
/// judge's answer.
fn scribe(
  config: Config,
  emit: fn(String) -> Nil,
  before: Dict(String, Int),
) -> fn(Dict(String, index.Row), String, Logged(String), State) ->
  Dict(String, index.Row) {
  fn(rows, concept, logged: Logged(String), state: State) {
    case logged.n > result.unwrap(dict.get(before, concept), 0) {
      False -> dict.insert(rows, concept, index.row(state))
      True -> {
        let rows = case event.counts(logged.event) {
          True -> {
            emit(protocol.state_line(concept, None, state))
            case memory.write(config.memory_dir, state) {
              Ok(Nil) -> Nil
              Error(e) ->
                log(
                  "couldn't write the memory page for "
                  <> concept
                  <> ": "
                  <> simplifile.describe_error(e),
                )
            }
            update_index(config.memory_dir, rows, state)
          }
          False -> rows
        }
        case judge.reply_of(logged.event) {
          Ok(reply) -> emit(protocol.followup_line(reply))
          Error(Nil) -> Nil
        }
        rows
      }
    }
  }
}

/// Rewrite `memory/index.md` if the concept's row changed, or the file is
/// gone.
fn update_index(
  memory_dir: String,
  rows: Dict(String, index.Row),
  new: State,
) -> Dict(String, index.Row) {
  let row = index.row(new)
  case
    dict.get(rows, new.concept) == Ok(row)
    && simplifile.is_file(index.path(memory_dir)) == Ok(True)
  {
    True -> rows
    False -> {
      let rows = dict.insert(rows, new.concept, row)
      write_index(memory_dir, dict.values(rows))
      rows
    }
  }
}

fn write_index(memory_dir: String, rows: List(index.Row)) -> Nil {
  case index.write(memory_dir, rows) {
    Ok(Nil) -> Nil
    Error(e) ->
      log("couldn't write memory/index.md: " <> simplifile.describe_error(e))
  }
}

/// A line on stderr, which the TUI ignores.
pub fn log(text: String) -> Nil {
  serve.log("coachd: " <> text)
}
