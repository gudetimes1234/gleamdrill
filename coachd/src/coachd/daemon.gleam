//// The daemon: a waggle hive with one run per concept, a scribe process that
//// subscribes to the runs, and the op handling that `coachd.main` drives from
//// stdin. Everything that writes goes through `emit`, one line at a time, so
//// a test can drive the daemon without a terminal.
////
//// - `append` folds an event into its concept's run (the log is the truth).
//// - After every applied event the scribe gets the step from `waggle.subscribe`,
////   emits the unprompted `state` line and rewrites `memory/<concept>.md`.
////   Never `apply`: it is pure.
//// - A run that crashes is restarted by the hive and replays its log; one that
////   idles for a minute stops and is woken by the next op. Either way it comes
////   back as a new process without subscribers, so every op checks the run's
////   pid and subscribes the scribe again when it changed.
//// - `offer_followup` asks the judge in a process of its own, so stdin keeps
////   being read; the judge's note comes back as an `append` line through
////   `feed_back`, the same path as the TUI's events.

import coachd/followup
import coachd/judge.{type Judge}
import coachd/memory
import coachd/protocol
import coachd/state.{type State}
import envoy
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/otp/actor
import gleam/result
import gleam/set
import gleam/string
import simplifile
import waggle.{type Run, type Step, Step}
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
    /// Where the judge's temporary working folders go.
    tmp_dir: String,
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
  )
}

/// The layout under one root folder (`<data home>/gleamdrill`), judge off.
pub fn config_in(root: String) -> Config {
  Config(
    runs_dir: root <> "/coachd/runs",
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

pub opaque type Daemon {
  Daemon(
    config: Config,
    hive: Coach,
    scribe: Subject(ScribeMsg),
    /// The run each concept's scribe subscription is for.
    watched: Dict(String, Pid),
    emit: fn(String) -> Nil,
    feed_back: fn(String) -> Nil,
    /// Judges asked and maybe still running, with their folders.
    judges: List(#(Pid, String)),
  )
}

/// Start the hive and the scribe. `emit` writes one protocol line;
/// `feed_back` hands the daemon a line of its own to handle, after the ones
/// already waiting (the judge's `judge_said` append).
pub fn start(
  config: Config,
  emit: fn(String) -> Nil,
  feed_back: fn(String) -> Nil,
) -> Result(Daemon, actor.StartError) {
  use coach <- result.map(
    hive.new(disk.logs(config.runs_dir), state.init, state.apply_json)
    |> hive.start,
  )
  let scribe = start_scribe(config.memory_dir, emit)
  Daemon(
    config:,
    hive: coach,
    scribe:,
    watched: dict.new(),
    emit:,
    feed_back:,
    judges: [],
  )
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
      let daemon = case current_state(daemon, concept) {
        Ok(#(daemon, state)) -> {
          daemon.emit(protocol.state_line(concept, req, state))
          daemon
        }
        Error(#(daemon, message)) -> {
          daemon.emit(protocol.error_line(req, message))
          daemon
        }
      }
      #(daemon, True)
    }
    protocol.OfferFollowup(request) -> {
      case daemon.config.judge, request.eligible {
        judge.Off, _ | _, [] -> {
          daemon.emit(protocol.followup_line(followup.default(request)))
          #(daemon, True)
        }
        _, _ -> {
          let dir = judge.folder(daemon.config.tmp_dir)
          let pid =
            process.spawn_unlinked(fn() { judge_offer(daemon, request, dir) })
          let judges = [
            #(pid, dir),
            ..list.filter(daemon.judges, fn(j) { process.is_alive(j.0) })
          ]
          #(Daemon(..daemon, judges:), True)
        }
      }
    }
    protocol.Quit -> {
      shutdown(daemon)
      #(daemon, False)
    }
  }
}

/// Before exiting (`quit` or EOF): stop every judge still running (its
/// child and their children are killed, its folder removed; the offer gets
/// no reply), then `flush`.
pub fn shutdown(daemon: Daemon) -> Nil {
  list.each(daemon.judges, fn(j) {
    let #(pid, dir) = j
    stop_judge(pid, 2000)
    let _ = simplifile.delete(dir)
    Nil
  })
  flush(daemon)
}

/// Every applied event has had its state line written and its memory page
/// rewritten. Logs are synced on every append, so nothing else is pending.
pub fn flush(daemon: Daemon) -> Nil {
  // A snapshot answers only after every earlier append to the run has been
  // applied, and so after its step was sent to the scribe.
  dict.each(daemon.watched, fn(concept, _pid) {
    let _ =
      rescue(fn() {
        hive.wake(daemon.hive, concept) |> result.map(waggle.snapshot)
      })
    Nil
  })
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

/// How many times an op tries a concept's run before it gives up: a run can
/// stop (idle) or crash between being woken and being asked.
const attempts = 5

/// Append an event and make sure it landed. `waggle.append` is a plain
/// message: sent to a run that has just died, it is lost. So every append is
/// followed by a snapshot from the same run, which answers only after the
/// append was written and applied, and must show the event's id. If the run
/// died, or the id is missing, the next attempt wakes the run that replaced
/// it and appends again; `apply` skips the id if the first try did land.
///
/// Once the id is in, the scribe is handed the state (`Settle`). The
/// subscription normally delivered that step already; if it was lost to a
/// restart, the scribe writes the line and page from this state instead.
fn append(
  daemon: Daemon,
  concept: String,
  id: String,
  event: String,
) -> Daemon {
  deliver(daemon, concept, id, event, 1, "")
}

fn deliver(
  daemon: Daemon,
  concept: String,
  id: String,
  event: String,
  attempt: Int,
  why: String,
) -> Daemon {
  case attempt > attempts {
    True -> {
      let message = "couldn't append " <> id <> " to " <> concept <> ": " <> why
      log(message)
      daemon.emit(protocol.error_line(None, message))
      daemon
    }
    False -> {
      let landed = {
        use #(daemon, run) <- result.try(run_for(daemon, concept))
        waggle.append(run, event)
        case rescue(fn() { waggle.snapshot(run) }) {
          Ok(state) ->
            case set.contains(state.seen, id) {
              True -> Ok(#(daemon, state))
              False -> Error(#(daemon, "the run lost the event"))
            }
          Error(why) -> Error(#(daemon, why))
        }
      }
      case landed {
        Ok(#(daemon, state)) -> {
          process.send(daemon.scribe, Settle(state))
          daemon
        }
        Error(#(daemon, why)) -> {
          process.sleep(10 * attempt)
          deliver(daemon, concept, id, event, attempt + 1, why)
        }
      }
    }
  }
}

fn current_state(
  daemon: Daemon,
  concept: String,
) -> Result(#(Daemon, State), #(Daemon, String)) {
  current_state_loop(daemon, concept, 1)
}

fn current_state_loop(
  daemon: Daemon,
  concept: String,
  attempt: Int,
) -> Result(#(Daemon, State), #(Daemon, String)) {
  let found = {
    use #(daemon, run) <- result.try(run_for(daemon, concept))
    rescue(fn() { waggle.snapshot(run) })
    |> result.map(fn(state) { #(daemon, state) })
    |> result.map_error(fn(why) { #(daemon, why) })
  }
  case found, attempt < attempts {
    Ok(found), _ -> Ok(found)
    Error(failed), False -> Error(failed)
    // The run stopped or crashed between the wake and the snapshot; the
    // next wake gets the one that replaced it.
    Error(#(daemon, _)), True -> {
      process.sleep(10 * attempt)
      current_state_loop(daemon, concept, attempt + 1)
    }
  }
}

/// The run for `concept`, woken if asleep, with the scribe subscribed to it.
fn run_for(
  daemon: Daemon,
  concept: String,
) -> Result(#(Daemon, Run(State, String)), #(Daemon, String)) {
  case rescue(fn() { hive.wake(daemon.hive, concept) }) {
    Ok(Ok(run)) -> {
      let pid = waggle.pid(run)
      case dict.get(daemon.watched, concept) {
        Ok(watched) if watched == pid -> Ok(#(daemon, run))
        _ ->
          case
            rescue(fn() {
              process.call(daemon.scribe, 5000, Watch(concept, run, _))
            })
          {
            Ok(Nil) -> {
              let watched = dict.insert(daemon.watched, concept, pid)
              Ok(#(Daemon(..daemon, watched:), run))
            }
            Error(why) ->
              Error(#(daemon, "couldn't watch " <> concept <> ": " <> why))
          }
      }
    }
    Ok(Error(why)) ->
      Error(#(
        daemon,
        "couldn't start " <> concept <> ": " <> string.inspect(why),
      ))
    Error(why) -> Error(#(daemon, "couldn't wake " <> concept <> ": " <> why))
  }
}

// ---------------------------------------------------------------- judge

/// Ask the judge and answer the offer: with its pick if it is accepted in
/// time, else the default. An accepted answer's note goes into the log as a
/// `judge_said` event first (fed back as an `append` line), then the reply
/// is written. A failed judge writes nothing to the log.
fn judge_offer(daemon: Daemon, request: followup.Request, dir: String) -> Nil {
  let config = daemon.config
  let page = case
    simplifile.read(memory.path(config.memory_dir, request.concept))
  {
    Ok(page) -> page
    Error(_) -> ""
  }
  let started = now_ms()
  case judge.ask(config.judge, request, page, dir, config.judge_timeout_ms) {
    Ok(verdict) -> {
      log(
        "judge answered "
        <> option.unwrap(request.req, "-")
        <> " in "
        <> int.to_string(now_ms() - started)
        <> " ms: pick "
        <> option.unwrap(verdict.pick, "null"),
      )
      case request.concept, verdict.note, verdict.approach {
        "", _, _ | _, "", "" -> Nil
        _, _, _ -> daemon.feed_back(judge_said_line(request, verdict))
      }
      daemon.emit(protocol.followup_line(judge.reply(request, verdict)))
    }
    Error(why) if why == judge.stopped ->
      log(
        "judge for " <> option.unwrap(request.req, "-") <> " stopped: quitting",
      )
    Error(why) -> {
      log(
        "judge failed for "
        <> option.unwrap(request.req, "-")
        <> " after "
        <> int.to_string(now_ms() - started)
        <> " ms ("
        <> why
        <> "); the default answers",
      )
      daemon.emit(protocol.followup_line(followup.default(request)))
    }
  }
}

fn judge_said_line(
  request: followup.Request,
  verdict: judge.Verdict,
) -> String {
  let at = now_ms()
  // The time keeps the id unique when a later TUI session reuses a req id.
  let id =
    "judge-" <> option.unwrap(request.req, "") <> "-" <> int.to_string(at)
  json.object([
    #("op", json.string("append")),
    #(
      "event",
      json.object([
        #("id", json.string(id)),
        #("concept", json.string(request.concept)),
        #("session", json.string("coachd")),
        #("at", json.int(at)),
        #("type", json.string("judge_said")),
        #("stem", json.string(request.stem)),
        #("approach", json.string(judge.clip(verdict.approach, 200))),
        #("note", json.string(judge.clip(verdict.note, 200))),
      ]),
    ),
  ])
  |> json.to_string
}

@external(erlang, "coachd_ffi", "now_ms")
fn now_ms() -> Int

@external(erlang, "coachd_ffi", "stop_judge")
fn stop_judge(pid: Pid, timeout_ms: Int) -> Nil

// ---------------------------------------------------------------- scribe

type ScribeMsg {
  /// Subscribe to `run`, the current run for `concept`. Replies once the
  /// subscription is in place, so an append sent after the reply is seen.
  Watch(concept: String, run: Run(State, String), reply: Subject(Nil))
  /// The state after an append the daemon has confirmed: write its line and
  /// page if the subscription hasn't already.
  Settle(state: State)
  /// Replies after every step received before it has been handled.
  Flush(reply: Subject(Nil))
}

type Incoming {
  Control(ScribeMsg)
  Stepped(Step(State, String))
}

type Scribe {
  Scribe(
    control: Subject(ScribeMsg),
    memory_dir: String,
    emit: fn(String) -> Nil,
    subscriptions: Dict(String, Subject(Step(State, String))),
    /// The last state written per concept. A state whose `applied` count
    /// isn't higher (a repeated id, an unknown event, a step already written
    /// through the other path) writes nothing.
    last: Dict(String, State),
  )
}

fn start_scribe(
  memory_dir: String,
  emit: fn(String) -> Nil,
) -> Subject(ScribeMsg) {
  let ready = process.new_subject()
  process.spawn(fn() {
    let control = process.new_subject()
    process.send(ready, control)
    scribe_loop(Scribe(
      control:,
      memory_dir:,
      emit:,
      subscriptions: dict.new(),
      last: dict.new(),
    ))
  })
  let assert Ok(control) = process.receive(ready, 5000)
  control
}

fn scribe_selector(scribe: Scribe) -> process.Selector(Incoming) {
  dict.fold(
    scribe.subscriptions,
    process.new_selector() |> process.select_map(scribe.control, Control),
    fn(selector, _concept, steps) {
      process.select_map(selector, steps, Stepped)
    },
  )
}

fn scribe_loop(scribe: Scribe) -> Nil {
  case process.selector_receive_forever(scribe_selector(scribe)) {
    Control(Watch(concept:, run:, reply:)) -> {
      // Replaces any subscription to the concept's previous run.
      let steps = waggle.subscribe(run)
      // The snapshot is answered after the Subscribe message (both are from
      // this process), so the subscription is live before the reply. Its
      // state is the starting point only the first time a concept is
      // watched: after a restart, `last` stays at what was last written, so
      // a step the old run never sent is still written on `Settle`.
      let last = case dict.has_key(scribe.last, concept) {
        True -> scribe.last
        False ->
          case rescue(fn() { waggle.snapshot(run) }) {
            Ok(state) -> dict.insert(scribe.last, concept, state)
            Error(_) -> scribe.last
          }
      }
      process.send(reply, Nil)
      scribe_loop(
        Scribe(
          ..scribe,
          subscriptions: dict.insert(scribe.subscriptions, concept, steps),
          last:,
        ),
      )
    }
    Control(Settle(state:)) -> scribe_loop(write(scribe, state))
    Control(Flush(reply:)) -> {
      process.send(reply, Nil)
      scribe_loop(scribe)
    }
    Stepped(Step(state:, ..)) -> scribe_loop(write(scribe, state))
  }
}

/// Write the state line and the memory page for `new`, unless a state at
/// least as far along has been written already.
fn write(scribe: Scribe, new: State) -> Scribe {
  let concept = new.concept
  case dict.get(scribe.last, concept) {
    Ok(old) if new.applied <= old.applied -> scribe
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
      Scribe(..scribe, last: dict.insert(scribe.last, concept, new))
    }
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
