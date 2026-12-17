//// The daemon: a waggle hive with one run per concept, a scribe process that
//// subscribes to the runs, and the op handling that `coachd.main` drives from
//// stdin. Everything that writes goes through `emit`, one line at a time, so
//// a test can drive the daemon without a terminal.
////
//// - `append` folds an event into its concept's run (the log is the truth).
//// - After every applied event the scribe gets the step from its
////   `hive.subscribe` subscription, emits the unprompted `state` line and
////   rewrites `memory/<concept>.md`. Never `apply`: it is pure.
//// - A run that crashes is restarted by the hive and replays its log; one that
////   idles for a minute stops and is woken by the next op. The hive keeps the
////   scribe's subscription across both.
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
import gleam/set.{type Set}
import gleam/string
import simplifile
import waggle.{type Update, Applied, Current}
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
    /// Concepts the scribe is subscribed to.
    watched: Set(String),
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
  let scribe = start_scribe(coach, config.memory_dir, emit)
  Daemon(
    config:,
    hive: coach,
    scribe:,
    watched: set.new(),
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
    control: Subject(ScribeMsg),
    memory_dir: String,
    emit: fn(String) -> Nil,
    subscriptions: List(Subject(Update(State, String))),
    /// Per concept, the step count `n` last seen and the state last written.
    /// An update whose `n` isn't higher was seen already; a state whose
    /// `applied` count isn't higher (a repeated id, an unknown event) writes
    /// nothing.
    last: Dict(String, #(Int, State)),
  )
}

fn start_scribe(
  hive: Coach,
  memory_dir: String,
  emit: fn(String) -> Nil,
) -> Subject(ScribeMsg) {
  let ready = process.new_subject()
  process.spawn(fn() {
    let control = process.new_subject()
    process.send(ready, control)
    scribe_loop(Scribe(
      hive:,
      control:,
      memory_dir:,
      emit:,
      subscriptions: [],
      last: dict.new(),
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
    // A run that replaced a crashed one starts with `Current`: the steps the
    // crashed run never sent are folded into its state, written here.
    Updated(Applied(n:, state:, ..)) | Updated(Current(n:, state:)) ->
      scribe_loop(write(scribe, n, state))
  }
}

/// Write the state line and the memory page for step `n`, unless it was seen
/// already or its state is no further along than the last one written.
fn write(scribe: Scribe, n: Int, new: State) -> Scribe {
  let concept = new.concept
  case dict.get(scribe.last, concept) {
    Ok(#(seen, _)) if n <= seen -> scribe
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
      Scribe(..scribe, last: dict.insert(scribe.last, concept, #(n, new)))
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
