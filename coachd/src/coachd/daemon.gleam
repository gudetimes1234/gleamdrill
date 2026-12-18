//// The daemon: a waggle hive with one run per concept, a scribe process that
//// subscribes to the runs, and the op handling that `coachd.main` drives from
//// stdin. Everything that writes goes through `emit`, one line at a time, so
//// a test can drive the daemon without a terminal.
////
//// - `append` folds an event into its concept's run (the log is the truth).
//// - After every applied event the scribe gets the step from its
////   `hive.subscribe` subscription, emits the unprompted `state` line and
////   rewrites `memory/<concept>.md`, and `memory/index.md` when the
////   concept's row in it changed. Never `apply`: it is pure. At start-up it
////   builds the index from every log (a replay, no run started).
//// - A run that crashes is restarted by the hive and replays its log; one that
////   idles for a minute stops and is woken by the next op. The hive keeps the
////   scribe's subscription across both.
//// - `offer_followup` asks the judge as waggle background work on the
////   concept's run, so stdin keeps being read; its answer lands in the log
////   as an event, and the scribe writes the `followup` reply from it.
//// - `history` reads a concept's log, and starts no run.
//// - v1.3: `coach_open` starts a question's live coach (`coachd/coach`) as
////   waggle background work on the question's own run, in a second hive
////   (`coachd/coach/`, id `<concept>/<stem>/<session>`); `coach_turn` and
////   `coach_close` reach it by message. Its turns and replies are appended
////   to that run, and its `coach_reply` and `coach_status` lines written by
////   the work. One live coach per question.

import coachd/coach as live
import coachd/followup
import coachd/history
import coachd/index
import coachd/judge.{type Judge}
import coachd/memory
import coachd/protocol
import coachd/state.{type State}
import coachd/transcript.{type Transcript}
import envoy
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/set.{type Set}
import gleam/string
import simplifile
import waggle.{type Log, type Update, Applied, Current}
import waggle/disk
import waggle/hive.{type Hive}

/// Where the daemon keeps its files, and its judge.
pub type Config {
  Config(
    runs_dir: String,
    pending_file: String,
    memory_dir: String,
    judge: Judge,
    judge_timeout_ms: Int,
    /// Where the judge's and the coach's temporary working folders go.
    tmp_dir: String,
    /// The coaches' runs: one log per question.
    coach_dir: String,
    coach: live.Command,
    coach_timeout_ms: Int,
  )
}

/// Files under `$XDG_DATA_HOME/gleamdrill` (default `~/.local/share`); the
/// judge from `GLEAMDRILL_JUDGE`, `GLEAMDRILL_JUDGE_CMD` and
/// `GLEAMDRILL_JUDGE_TIMEOUT_MS`.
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
    tmp_dir: case envoy.get("TMPDIR") {
      Ok(dir) if dir != "" -> dir
      _ -> "/tmp"
    },
  )
}

pub type Coach =
  Hive(String, State, String)

/// The coaches' hive: one run per question, its transcript the state.
pub type Coaches =
  Hive(String, Transcript, String)

/// A question's coach that may still be running.
type Live {
  Live(
    open: live.Open,
    key: String,
    /// The process that watches the work (`background_with`).
    watcher: Pid,
    orders: Subject(live.Order),
  )
}

pub opaque type Daemon {
  Daemon(
    config: Config,
    hive: Coach,
    scribe: Subject(ScribeMsg),
    /// Concepts the scribe is subscribed to.
    watched: Set(String),
    emit: fn(String) -> Nil,
    /// Judges asked and maybe still running: the concept and the process
    /// that watches the judge's work.
    judges: List(#(String, Pid)),
    coaches: Coaches,
    /// Coaches opened and not closed, newest first.
    live: List(Live),
    /// The watchers of coaches told to close, which may still be closing.
    closing: List(Pid),
  )
}

/// Start the hive and the scribe. `emit` writes one protocol line.
pub fn start(
  config: Config,
  emit: fn(String) -> Nil,
) -> Result(Daemon, actor.StartError) {
  use coach <- result.try(
    hive.new(disk.logs(config.runs_dir), state.init, state.apply_json)
    |> hive.start,
  )
  use coaches <- result.map(
    hive.new(
      disk.logs(config.coach_dir),
      transcript.init,
      transcript.apply_json,
    )
    |> hive.start,
  )
  let scribe = start_scribe(coach, config, emit)
  Daemon(
    config:,
    hive: coach,
    scribe:,
    watched: set.new(),
    emit:,
    judges: [],
    coaches:,
    live: [],
    closing: [],
  )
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
    protocol.Append(concept:, id:, event:) -> #(
      append(daemon, concept, id, event),
      True,
    )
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
      case rescue(fn() { disk.logs(daemon.config.runs_dir)(concept).read() }) {
        Ok(events) -> {
          let points = history.points(events, concept, state.apply_json)
          daemon.emit(protocol.history_line(concept, req, points))
        }
        Error(why) ->
          daemon.emit(protocol.error_line(
            req,
            "couldn't read the log of " <> concept <> ": " <> why,
          ))
      }
      #(daemon, True)
    }
    protocol.OfferFollowup(request) -> {
      case daemon.config.judge, request.eligible {
        judge.Off, _ | _, [] -> {
          daemon.emit(protocol.followup_line(followup.default(request)))
          #(daemon, True)
        }
        _, _ -> #(ask_judge(daemon, request), True)
      }
    }
    protocol.CoachOpen(open) -> #(open_coach(daemon, open), True)
    protocol.CoachTurn(req:, concept:, stem:, text:, reason:) -> {
      let daemon = prune(daemon)
      case find_live(daemon, req, concept, stem) {
        Ok(coach) -> process.send(coach.orders, live.Turn(text:, reason:))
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

/// Before exiting (`quit` or EOF): cancel every judge still running (its
/// child and the processes under it are killed, its folder removed; the
/// offer gets no reply), then `flush`.
pub fn shutdown(daemon: Daemon) -> Nil {
  // Each coach is stopped as `waggle.cancel` stops work: its watcher gets an
  // exit signal, kills the work and runs its cleanups (the child and every
  // process under it killed, its folder removed). Nothing more is logged.
  let coaches =
    list.filter_map(daemon.live, fn(coach) {
      case process.is_alive(coach.watcher) {
        True -> {
          process.send_abnormal_exit(coach.watcher, "cancel")
          Ok(coach.watcher)
        }
        False -> Error(Nil)
      }
    })
  list.each(coaches, await_cancelled)
  // A coach told to close finishes closing (its child killed, its event
  // logged), or is cancelled.
  list.each(daemon.closing, fn(watcher) {
    case process.is_alive(watcher) && !wait_down(watcher, 3000) {
      True -> {
        process.send_abnormal_exit(watcher, "cancel")
        await_cancelled(watcher)
      }
      False -> Nil
    }
  })
  let running = list.filter(daemon.judges, fn(j) { process.is_alive(j.1) })
  running
  |> list.map(fn(j) { j.0 })
  |> list.unique
  |> list.each(fn(concept) {
    case hive.wake(daemon.hive, concept) {
      Ok(run) -> waggle.cancel(run)
      Error(_) -> Nil
    }
  })
  list.each(running, fn(j) { await_cancelled(j.1) })
  flush(daemon)
}

/// Wait until a cancelled judge's watcher has run its cleanups and gone.
/// One whose run was replaced after a crash didn't get the cancel: it is
/// sent the same exit signal `waggle.cancel` sends. Killed as a last resort.
fn await_cancelled(watcher: Pid) -> Nil {
  case wait_down(watcher, 3000) {
    True -> Nil
    False -> {
      process.send_abnormal_exit(watcher, "cancel")
      case wait_down(watcher, 3000) {
        True -> Nil
        False -> {
          log("a judge didn't stop when cancelled: killed")
          process.kill(watcher)
        }
      }
    }
  }
}

fn wait_down(pid: Pid, timeout: Int) -> Bool {
  let monitor = process.monitor(pid)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(timeout)
  process.demonitor_process(monitor)
  down == Ok(Nil)
}

/// Every applied event has had its state line written and its memory page
/// rewritten. Logs are synced on every append, so nothing else is pending.
pub fn flush(daemon: Daemon) -> Nil {
  // A confirmed append returns after its run sent the step to the scribe,
  // so the scribe has every step by now; Flush answers once it has written
  // them.
  let _ = rescue(fn() { process.call(daemon.scribe, 10_000, Flush) })
  Nil
}

/// Append each line of the pending file (events the TUI kept while the
/// daemon was off), then empty it. Lines already in a log are skipped by the
/// id check, so a replay twice is harmless.
pub fn replay_pending(daemon: Daemon) -> Daemon {
  let file = daemon.config.pending_file
  case simplifile.read(file) {
    Error(_) -> daemon
    Ok(text) -> {
      let daemon =
        string.split(text, "\n")
        |> list.map(string.trim)
        |> list.filter(fn(line) { line != "" })
        |> list.fold(daemon, fn(daemon, line) {
          case json.parse(line, protocol.routing_decoder()) {
            Ok(#(concept, id)) -> append(daemon, concept, id, line)
            Error(_) -> {
              log("pending.jsonl: skipped a line that isn't an event: " <> line)
              daemon
            }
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

/// Append an event: `hive.append` returns once the event is in the log and
/// the state, and tries once more on the run that replaced one that died.
/// That retry can write the event twice; `apply` skips the id the second
/// time. Before the first append for a concept the scribe subscribes to it,
/// so every applied step reaches it.
fn append(
  daemon: Daemon,
  concept: String,
  id: String,
  event: String,
) -> Daemon {
  let appended = {
    use daemon <- result.try(watch(daemon, concept))
    hive.append(daemon.hive, concept, event)
    |> result.map(fn(_) { daemon })
    |> result.map_error(fn(e) { #(daemon, describe(e)) })
  }
  case appended {
    Ok(daemon) -> daemon
    Error(#(daemon, why)) -> {
      let message = "couldn't append " <> id <> " to " <> concept <> ": " <> why
      log(message)
      daemon.emit(protocol.error_line(None, message))
      daemon
    }
  }
}

/// Have the scribe subscribe to `concept`, once per concept: the hive keeps
/// the subscription across crashes and idle stops.
fn watch(daemon: Daemon, concept: String) -> Result(Daemon, #(Daemon, String)) {
  case set.contains(daemon.watched, concept) {
    True -> Ok(daemon)
    False ->
      case
        rescue(fn() { process.call(daemon.scribe, 15_000, Watch(concept, _)) })
      {
        Ok(Ok(Nil)) ->
          Ok(Daemon(..daemon, watched: set.insert(daemon.watched, concept)))
        Ok(Error(why)) | Error(why) ->
          Error(#(daemon, "couldn't watch " <> concept <> ": " <> why))
      }
  }
}

fn describe(error: waggle.RunError) -> String {
  case error {
    waggle.RunDown(reason) -> "the run went down (" <> reason <> ")"
    waggle.NoReply -> "the run didn't answer in time"
    waggle.NotStarted(why) -> "couldn't start the run: " <> string.inspect(why)
  }
}

// ---------------------------------------------------------------- judge

/// Ask the judge as `waggle.background_with` work on the concept's run, so
/// stdin keeps being read. Its answer lands in the log as an event (an
/// accepted answer as `judge_said`; anything else, the time limit included,
/// as `judge_failed`), and the scribe writes the `followup` reply from that
/// event. If the run can't be had, the default answers at once.
fn ask_judge(daemon: Daemon, request: followup.Request) -> Daemon {
  let concept = request.concept
  let woken = {
    use daemon <- result.try(case concept {
      "" -> Error(#(daemon, "the offer has no concept"))
      _ -> watch(daemon, concept)
    })
    hive.wake(daemon.hive, concept)
    |> result.map(fn(run) { #(daemon, run) })
    |> result.map_error(fn(e) { #(daemon, string.inspect(e)) })
  }
  case woken {
    Error(#(daemon, why)) -> {
      log("judge not asked (" <> why <> "); the default answers")
      daemon.emit(protocol.followup_line(followup.default(request)))
      daemon
    }
    Ok(#(daemon, run)) -> {
      let config = daemon.config
      let dir = judge.folder(config.tmp_dir)
      let started = now_ms()
      let watcher =
        waggle.background_with(
          run,
          fn() { judge_work(config, request, dir, started) },
          waggle.options()
            |> waggle.timeout(config.judge_timeout_ms)
            |> waggle.on_cancel(fn() {
              let _ = simplifile.delete(dir)
              Nil
            })
            |> waggle.on_failure(fn(ending) {
              let why = case ending {
                waggle.TimedOut -> "timed out"
                waggle.Crashed(reason) -> "crashed: " <> reason
                waggle.NoneAccepted -> "no answer"
                waggle.Cancelled -> "cancelled"
              }
              judge_failed(request, why, started)
            }),
        )
      let judges = [
        #(concept, watcher),
        ..list.filter(daemon.judges, fn(j) { process.is_alive(j.1) })
      ]
      Daemon(..daemon, judges:)
    }
  }
}

/// The judge's work: ask it, and return the event its answer lands as.
fn judge_work(
  config: Config,
  request: followup.Request,
  dir: String,
  started: Int,
) -> String {
  let page = case
    simplifile.read(memory.path(config.memory_dir, request.concept))
  {
    Ok(page) -> page
    Error(_) -> ""
  }
  case judge.ask(config.judge, request, page, dir) {
    Ok(verdict) -> {
      log(
        "judge answered "
        <> option.unwrap(request.req, "-")
        <> " in "
        <> int.to_string(now_ms() - started)
        <> " ms: pick "
        <> option.unwrap(verdict.pick, "null"),
      )
      judge.said_event(request, verdict, now_ms())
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
  judge.failed_event(request, why, now_ms())
}

@external(erlang, "coachd_ffi", "now_ms")
fn now_ms() -> Int

// ---------------------------------------------------------------- the coach

/// How long `coach_open` waits for the work to hand over its subject (it is
/// the work's first step, so this is only a guard).
const coach_hand_ms = 5000

/// Start the question's coach as `waggle.background_with` work on the
/// question's run. A coach still open for the same question is closed
/// first, so there is at most one per question.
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
      fail("couldn't start the question's run: " <> string.inspect(e))
    command, Ok(run) -> {
      let coaches = daemon.coaches
      let emit = daemon.emit
      let hooks =
        live.Hooks(
          record: fn(event) {
            case hive.append(coaches, key, event) {
              Ok(_) -> Nil
              Error(e) ->
                log(
                  "couldn't log the coach's event for "
                  <> key
                  <> ": "
                  <> describe(e),
                )
            }
          },
          emit:,
          now: now_ms,
        )
      let dir = live.folder(config.tmp_dir)
      let hand = process.new_subject()
      let watcher =
        waggle.background_with(
          run,
          fn() { live.work(command, open, dir, hand, hooks) },
          waggle.options()
            |> waggle.timeout(config.coach_timeout_ms)
            |> waggle.on_cancel(fn() {
              let _ = simplifile.delete(dir)
              Nil
            })
            |> waggle.on_failure(fn(ending) {
              case ending {
                waggle.TimedOut ->
                  live.failed(
                    open,
                    "timed out after "
                      <> int.to_string(config.coach_timeout_ms)
                      <> " ms",
                    False,
                    hooks,
                  )
                waggle.Crashed(reason) ->
                  live.failed(open, "crashed: " <> reason, True, hooks)
                waggle.NoneAccepted | waggle.Cancelled ->
                  live.failed(open, "stopped", True, hooks)
              }
            }),
        )
      case process.receive(hand, coach_hand_ms) {
        Ok(orders) ->
          Daemon(..daemon, live: [
            Live(open:, key:, watcher:, orders:),
            ..daemon.live
          ])
        Error(Nil) -> {
          process.send_abnormal_exit(watcher, "cancel")
          fail("the coach's work didn't start")
        }
      }
    }
  }
}

/// Tell a coach to close (it kills its child and removes its folder) and
/// forget it.
fn close_live(daemon: Daemon, coach: Live) -> Daemon {
  process.send(coach.orders, live.Close)
  Daemon(
    ..daemon,
    live: list.filter(daemon.live, fn(c) { c != coach }),
    closing: [coach.watcher, ..daemon.closing],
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

/// Forget coaches whose work has ended.
fn prune(daemon: Daemon) -> Daemon {
  Daemon(
    ..daemon,
    live: list.filter(daemon.live, fn(coach) { process.is_alive(coach.watcher) }),
    closing: list.filter(daemon.closing, process.is_alive),
  )
}

@external(erlang, "coachd_ffi", "on_path")
fn on_path(program: String) -> Bool

// ---------------------------------------------------------------- scribe

type ScribeMsg {
  /// Subscribe to `concept` through the hive. Replies once the subscription
  /// is in place, so an append sent after the reply is seen.
  Watch(concept: String, reply: Subject(Result(Nil, String)))
  /// Replies after every update received before it has been handled.
  Flush(reply: Subject(Nil))
}

type Incoming {
  Control(ScribeMsg)
  Updated(Update(State, String))
}

type Scribe {
  Scribe(
    hive: Coach,
    /// The concepts' logs, read for the events a `Current` update folds in.
    logs: fn(String) -> Log(String),
    control: Subject(ScribeMsg),
    memory_dir: String,
    emit: fn(String) -> Nil,
    /// Every concept's row in `memory/index.md`, as last written.
    index: Dict(String, index.Row),
    subscriptions: List(Subject(Update(State, String))),
    /// Per concept, the step count `n` last seen and the state last written.
    /// An update whose `n` isn't higher was seen already; a state whose
    /// `applied` count isn't higher (a repeated id, an unknown event) writes
    /// nothing.
    last: Dict(String, #(Int, State)),
    /// Ids of judge events whose `followup` reply has been written.
    replied: Set(String),
  )
}

fn start_scribe(
  hive: Coach,
  config: Config,
  emit: fn(String) -> Nil,
) -> Subject(ScribeMsg) {
  let ready = process.new_subject()
  process.spawn(fn() {
    let control = process.new_subject()
    process.send(ready, control)
    // The index from every log, before the first message: a `Watch` (and so
    // any append) waits for it, `ready` doesn't.
    let rows = case rescue(fn() { index.from_logs(config.runs_dir) }) {
      Ok(rows) -> rows
      Error(why) -> {
        log("couldn't read the logs for memory/index.md: " <> why)
        []
      }
    }
    write_index(config.memory_dir, rows)
    scribe_loop(Scribe(
      hive:,
      logs: disk.logs(config.runs_dir),
      control:,
      memory_dir: config.memory_dir,
      emit:,
      index: list.fold(rows, dict.new(), fn(d, row) {
        dict.insert(d, row.concept, row)
      }),
      subscriptions: [],
      last: dict.new(),
      replied: set.new(),
    ))
  })
  let assert Ok(control) = process.receive(ready, 5000)
  control
}

fn scribe_selector(scribe: Scribe) -> process.Selector(Incoming) {
  list.fold(
    scribe.subscriptions,
    process.new_selector() |> process.select_map(scribe.control, Control),
    fn(selector, updates) { process.select_map(selector, updates, Updated) },
  )
}

fn scribe_loop(scribe: Scribe) -> Nil {
  case process.selector_receive_forever(scribe_selector(scribe)) {
    Control(Watch(concept:, reply:)) ->
      case hive.subscribe(scribe.hive, concept) {
        Ok(#(n, state, updates)) -> {
          process.send(reply, Ok(Nil))
          // The state it starts from was written (or needed no line) before.
          scribe_loop(
            Scribe(
              ..scribe,
              subscriptions: [updates, ..scribe.subscriptions],
              last: dict.insert(scribe.last, concept, #(n, state)),
            ),
          )
        }
        Error(e) -> {
          process.send(reply, Error(describe(e)))
          scribe_loop(scribe)
        }
      }
    Control(Flush(reply:)) -> {
      process.send(reply, Nil)
      scribe_loop(scribe)
    }
    Updated(Applied(n:, event:, state:)) ->
      scribe_loop(case seen(scribe, state.concept, n) {
        True -> scribe
        False -> write(scribe, n, state) |> reply(event)
      })
    // A run that replaced a crashed one starts with `Current`: the steps the
    // crashed run never sent are folded into its state, written here, and
    // their events are read from the log for any judge reply among them.
    Updated(Current(n:, state:)) -> {
      let concept = state.concept
      scribe_loop(case dict.get(scribe.last, concept) {
        Ok(#(last_n, _)) if n <= last_n -> scribe
        last -> {
          let from = case last {
            Ok(#(last_n, _)) -> last_n
            Error(Nil) -> n
          }
          let missed =
            scribe.logs(concept).read()
            |> list.drop(from)
            |> list.take(n - from)
          list.fold(missed, write(scribe, n, state), reply)
        }
      })
    }
  }
}

fn seen(scribe: Scribe, concept: String, n: Int) -> Bool {
  case dict.get(scribe.last, concept) {
    Ok(#(last_n, _)) -> n <= last_n
    Error(Nil) -> False
  }
}

/// Write the `followup` reply a judge event stands for, once per event id
/// (an append retried after a crash can put an event in the log twice).
fn reply(scribe: Scribe, event: String) -> Scribe {
  case judge.reply_of(event) {
    Ok(#(id, answer)) ->
      case set.contains(scribe.replied, id) {
        True -> scribe
        False -> {
          scribe.emit(protocol.followup_line(answer))
          Scribe(..scribe, replied: set.insert(scribe.replied, id))
        }
      }
    Error(Nil) -> scribe
  }
}

/// Write the state line and the memory page for step `n`, unless it was seen
/// already or its state is no further along than the last one written.
fn write(scribe: Scribe, n: Int, new: State) -> Scribe {
  let concept = new.concept
  case dict.get(scribe.last, concept) {
    Ok(#(last_n, _)) if n <= last_n -> scribe
    Ok(#(_, old)) if new.applied <= old.applied ->
      Scribe(..scribe, last: dict.insert(scribe.last, concept, #(n, old)))
    _ -> {
      scribe.emit(protocol.state_line(concept, None, new))
      case memory.write(scribe.memory_dir, new) {
        Ok(Nil) -> Nil
        Error(e) ->
          log(
            "couldn't write the memory page for "
            <> concept
            <> ": "
            <> simplifile.describe_error(e),
          )
      }
      Scribe(
        ..scribe,
        last: dict.insert(scribe.last, concept, #(n, new)),
        index: update_index(scribe, new),
      )
    }
  }
}

/// Rewrite `memory/index.md` if the concept's row changed, or the file is
/// gone.
fn update_index(scribe: Scribe, new: State) -> Dict(String, index.Row) {
  let row = index.row(new)
  case
    dict.get(scribe.index, new.concept) == Ok(row)
    && simplifile.is_file(index.path(scribe.memory_dir)) == Ok(True)
  {
    True -> scribe.index
    False -> {
      let rows = dict.insert(scribe.index, new.concept, row)
      write_index(scribe.memory_dir, dict.values(rows))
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

// ---------------------------------------------------------------- ffi

/// Run `f`, turning a panic or an exit (a call that timed out, a run that
/// died mid-call) into an error, so one bad op never stops the daemon.
@external(erlang, "coachd_ffi", "rescue")
pub fn rescue(f: fn() -> a) -> Result(a, String)

/// A line on stderr, which the TUI ignores.
@external(erlang, "coachd_ffi", "log")
pub fn log(text: String) -> Nil
