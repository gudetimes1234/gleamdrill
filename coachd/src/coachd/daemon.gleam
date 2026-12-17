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

import coachd/followup
import coachd/memory
import coachd/protocol
import coachd/state.{type State}
import envoy
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/erlang/process.{type Pid, type Subject}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/otp/actor
import gleam/result
import gleam/string
import simplifile
import waggle.{type Run, type Step, Step}
import waggle/disk
import waggle/hive.{type Hive}

/// Where the daemon keeps its files.
pub type Config {
  Config(runs_dir: String, pending_file: String, memory_dir: String)
}

/// Files under `$XDG_DATA_HOME/gleamdrill` (default `~/.local/share`).
pub fn config_from_env() -> Config {
  let data_home = case envoy.get("XDG_DATA_HOME") {
    Ok(dir) if dir != "" -> dir
    _ -> result.unwrap(envoy.get("HOME"), ".") <> "/.local/share"
  }
  config_in(data_home <> "/gleamdrill")
}

/// The layout under one root folder (`<data home>/gleamdrill`).
pub fn config_in(root: String) -> Config {
  Config(
    runs_dir: root <> "/coachd/runs",
    pending_file: root <> "/coachd/pending.jsonl",
    memory_dir: root <> "/memory",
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
  )
}

/// Start the hive and the scribe. `emit` writes one protocol line.
pub fn start(
  config: Config,
  emit: fn(String) -> Nil,
) -> Result(Daemon, actor.StartError) {
  use coach <- result.map(
    hive.new(disk.logs(config.runs_dir), state.init, state.apply_json)
    |> hive.start,
  )
  let scribe = start_scribe(config.memory_dir, emit)
  Daemon(config:, hive: coach, scribe:, watched: dict.new(), emit:)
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
    protocol.Append(concept:, event:) -> #(append(daemon, concept, event), True)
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
      // v1: the default pick, straight away. M3 runs the judge in the
      // background here and answers when it lands or after 15 s.
      daemon.emit(protocol.followup_line(followup.default(request)))
      #(daemon, True)
    }
    protocol.Quit -> {
      flush(daemon)
      #(daemon, False)
    }
  }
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
          case json.parse(line, routing_decoder()) {
            Ok(concept) -> append(daemon, concept, line)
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

fn routing_decoder() -> decode.Decoder(String) {
  use concept <- decode.field("concept", decode.string)
  use _id <- decode.field("id", decode.string)
  decode.success(concept)
}

fn append(daemon: Daemon, concept: String, event: String) -> Daemon {
  case run_for(daemon, concept) {
    Ok(#(daemon, run)) -> {
      waggle.append(run, event)
      daemon
    }
    Error(#(daemon, message)) -> {
      daemon.emit(protocol.error_line(None, message))
      daemon
    }
  }
}

fn current_state(
  daemon: Daemon,
  concept: String,
) -> Result(#(Daemon, State), #(Daemon, String)) {
  let attempt = fn(daemon) {
    use #(daemon, run) <- result.try(run_for(daemon, concept))
    rescue(fn() { waggle.snapshot(run) })
    |> result.map(fn(state) { #(daemon, state) })
    |> result.map_error(fn(why) { #(daemon, why) })
  }
  // The run may stop (idle) or crash between the wake and the snapshot; a
  // second wake gets the one that replaced it.
  case attempt(daemon) {
    Ok(found) -> Ok(found)
    Error(#(daemon, _)) -> attempt(daemon)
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

// ---------------------------------------------------------------- scribe

type ScribeMsg {
  /// Subscribe to `run`, the current run for `concept`. Replies once the
  /// subscription is in place, so an append sent after the reply is seen.
  Watch(concept: String, run: Run(State, String), reply: Subject(Nil))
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
    /// The last state seen per concept: a step that changes nothing (a
    /// repeated id, an unknown event) writes nothing.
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
      let steps = waggle.subscribe(run)
      // The snapshot is answered after the Subscribe message (both are from
      // this process), so the subscription is live before the reply.
      let last = case rescue(fn() { waggle.snapshot(run) }) {
        Ok(state) -> dict.insert(scribe.last, concept, state)
        Error(_) -> scribe.last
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
    Control(Flush(reply:)) -> {
      process.send(reply, Nil)
      scribe_loop(scribe)
    }
    Stepped(Step(state: new, ..)) -> {
      let concept = new.concept
      case dict.get(scribe.last, concept) {
        Ok(old) if old == new -> scribe_loop(scribe)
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
          scribe_loop(
            Scribe(..scribe, last: dict.insert(scribe.last, concept, new)),
          )
        }
      }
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
