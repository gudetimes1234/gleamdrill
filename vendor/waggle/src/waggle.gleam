//// Agent runs as BEAM processes.
////
//// A run is a process that holds some state. The state changes only through
//// events, which a pure function folds in one at a time:
//// `apply(state, event) -> state`. Every event also goes to the run's log, so
//// a run that dies can be started again and replay the log back to the same
//// state.
////
//// The log keeps each event in an envelope, `Logged(id, at, n, event)`: an id
//// that makes appends safe to retry (a repeated id is dropped), the time it
//// was written and its place in the log. The run stamps `at` and `n` when it
//// writes the event, and a replay reads them back, so `apply` stays pure.
////
//// Slow work, such as a model call, runs in its own process with
//// `background`, `race` or `gather`, and its answer comes back as an event.
//// The run keeps answering `snapshot` meanwhile, and replaying never calls the
//// model again, because its answer is already in the log.
////
//// ## Quick start
////
//// ```gleam
//// import waggle
////
//// // The state is a total, and each event adds to it. `apply` must be pure:
//// // no clock, no randomness, no I/O.
//// fn apply(total: Int, event: Int) -> Int {
////   total + event
//// }
////
//// pub fn main() {
////   let assert Ok(log) = waggle.start_log()
////   let assert Ok(run) = waggle.start(log, 0, apply)
////
////   let assert Ok(2) = waggle.append_confirmed(run, 2, 1000)
////   let work = waggle.background(run, fn() { 3 })  // its own process
////
////   let assert Ok(Nil) = waggle.await(work, 1000)
////   waggle.snapshot(run)
////   // -> Ok(5)
//// }
//// ```
////
//// - `append_with_id` makes an append safe to retry: the run drops an id it
////   already has, across restarts too.
//// - `start_worker` runs work that takes messages and emits events as it
////   goes, such as a chat with a model that stays open across turns.
//// - `waggle/hive` keeps one run per id under a supervisor, starts each run
////   on demand and stops it when idle. Its subscriptions last across
////   restarts, and its projections fold every event of every id.
//// - `waggle/disk` keeps logs in files, with a codec of your choice.
//// - `waggle/command` runs a CLI once; `waggle/process` keeps one open and
////   talks to it in lines; `waggle/serve` answers lines on stdin and
////   stdout; `waggle/testing` helps test all of it.
//// - The guides cover the rest: getting started, rules for `apply`,
////   projections, workers, and how waggle lines up with LangGraph.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/set.{type Set}
import gleam/string
import waggle/internal

// ---------------------------------------------------------------- events

/// An event as the log keeps it.
///
/// - `id`: unique per event. A run drops an event whose id it already has,
///   so an append is safe to retry. Events read from a waggle 0.1 or 0.2
///   log have the id their `disk.legacy` reader gave them, or `""`; an empty
///   id is never treated as a repeat.
/// - `at`: when the run wrote it, in ms since the Unix epoch (system time).
///   0 for 0.1 and 0.2 events with no time of their own.
/// - `n`: its place in the log. The first event is 1, and each one after it
///   is one more.
/// - `event`: the event itself.
///
/// `apply` gets only `event`, unless you start the run with `start_logged`
/// (or `hive.new_logged`), whose `apply` gets the whole envelope. Either way
/// a replay reads `id`, `at` and `n` from the log, so `apply` stays pure.
pub type Logged(event) {
  Logged(id: String, at: Int, n: Int, event: event)
}

/// A new event id: 26 characters, unique, and later ids sort after earlier
/// ones. `append` and `append_confirmed` use one for each event; pass your
/// own to `append_with_id` when a retry must find the first attempt.
@external(erlang, "waggle_ffi", "new_id")
pub fn new_id() -> String

@external(erlang, "waggle_ffi", "now_ms")
fn now_ms() -> Int

// ---------------------------------------------------------------- logs

/// Where a run's events are kept: in memory (`start_log`), in a file
/// (`waggle/disk`), or anywhere else with `new_log`. A run is the only writer
/// to its log; anyone can read it, also while the run writes.
pub opaque type Log(event) {
  Log(
    read: fn() -> Result(Contents(event), LogError),
    write: fn(Logged(event)) -> Result(Nil, LogError),
  )
}

/// Everything in a log: the events it could read, oldest first, and the
/// entries it had to skip.
pub type Contents(event) {
  Contents(events: List(Logged(event)), skipped: List(Skipped))
}

/// An entry a log couldn't turn into an event: its codec couldn't decode it
/// (an event type that has lost a variant), or its bytes were damaged
/// (`id` is then `""` and `n` 0). A run counts a skipped entry's `id` and `n`,
/// so the id is still dropped if it comes again, and the next event gets an
/// `n` after it.
pub type Skipped {
  Skipped(id: String, at: Int, n: Int, reason: String)
}

/// Why a log couldn't be read or written.
pub type LogError {
  /// Reading failed: a file error, or the process that keeps a memory log
  /// has stopped.
  ReadFailed(reason: String)
  /// Writing failed. The event is not in the state.
  WriteFailed(reason: String)
  /// The codec couldn't decode an entry, and the log was set to fail on
  /// those (`disk.on_unknown(codec, disk.Fail)`).
  Undecodable(id: String, n: Int, reason: String)
}

/// A log made of your own two functions, for a database or a stream.
/// `read` returns every entry, oldest first. `write` adds one at the end and
/// returns once it is kept: a run confirms an event only after `write`
/// returns `Ok`.
///
/// ```gleam
/// waggle.new_log(
///   read: fn() { Ok(waggle.Contents(events: my_store.all(), skipped: [])) },
///   write: fn(logged) { my_store.insert(logged) },
/// )
/// ```
pub fn new_log(
  read read: fn() -> Result(Contents(event), LogError),
  write write: fn(Logged(event)) -> Result(Nil, LogError),
) -> Log(event) {
  Log(read:, write:)
}

/// Every event in the log, oldest first, without starting a run. Safe while
/// a run writes to the log: you get the events written before the read.
///
/// The events are as stored: a log written by waggle 0.1 or 0.2 can hold
/// the same event twice. `fold` and `steps` skip the repeat the way a run does.
pub fn read(log: Log(event)) -> Result(List(Logged(event)), LogError) {
  log.read() |> result.map(fn(contents) { contents.events })
}

/// `read`, with the entries the log had to skip.
pub fn read_contents(log: Log(event)) -> Result(Contents(event), LogError) {
  log.read()
}

/// Add an entry at the end of the log, as a run does. For tools that copy or
/// convert logs: never write to a log a run is using.
pub fn write(log: Log(event), logged: Logged(event)) -> Result(Nil, LogError) {
  log.write(logged)
}

type LogMsg(key, event) {
  LogWrite(key, Logged(event), reply: Subject(Nil))
  LogRead(key, reply: Subject(List(Logged(event))))
}

/// A log kept in memory, by a process of its own, so it outlives any run
/// that crashes. Gone when the program stops: use `waggle/disk` to keep it.
///
/// The log's process is linked to the caller.
///
/// ```gleam
/// let assert Ok(log) = waggle.start_log()
/// let assert Ok(run) = waggle.start(log, 0, apply)
/// ```
pub fn start_log() -> Result(Log(event), RunError) {
  use logs <- result.map(start_logs())
  logs(Nil)
}

/// Many in-memory logs, one per key, kept by one process. Give it to
/// `waggle/hive` so each id gets its own log.
///
/// ```gleam
/// let assert Ok(logs) = waggle.start_logs()
/// let assert Ok(bees) = hive.new(logs, fn(_id) { 0 }, apply) |> hive.start
/// ```
pub fn start_logs() -> Result(fn(key) -> Log(event), RunError) {
  use started <- result.map(
    actor.new(dict.new())
    |> actor.on_message(logs_loop)
    |> actor.start
    |> result.map_error(fn(error) { StartFailed(describe_start(error)) }),
  )
  let store = started.data
  let pid = started.pid
  fn(key) {
    Log(
      read: fn() {
        call(store, pid, 5000, LogRead(key, _))
        |> result.map(fn(events) { Contents(events:, skipped: []) })
        |> result.map_error(fn(why) { ReadFailed(describe_log_call(why)) })
      },
      write: fn(logged) {
        call(store, pid, 5000, LogWrite(key, logged, _))
        |> result.map_error(fn(why) { WriteFailed(describe_log_call(why)) })
      },
    )
  }
}

fn describe_log_call(why: Option(process.Down)) -> String {
  case why {
    Some(_) -> "the log's process has stopped"
    None -> "the log's process didn't answer in time"
  }
}

fn logs_loop(
  logs: Dict(key, List(Logged(event))),
  msg: LogMsg(key, event),
) -> actor.Next(Dict(key, List(Logged(event))), LogMsg(key, event)) {
  case msg {
    LogWrite(key, logged, reply) -> {
      let logs =
        dict.upsert(logs, key, fn(events) {
          [logged, ..option.unwrap(events, [])]
        })
      process.send(reply, Nil)
      actor.continue(logs)
    }
    LogRead(key, reply) -> {
      let events = dict.get(logs, key) |> result.unwrap([])
      process.send(reply, list.reverse(events))
      actor.continue(logs)
    }
  }
}

// ---------------------------------------------------------------- replaying

/// Fold events into a state, the way a run does on replay: each event goes
/// through `apply` once, and an event whose id came before is skipped. Works
/// on any list, such as `read(log)` or `hive.events(hive, id)`, without a run.
///
/// Replaying with a different `apply` (other formula numbers, a fixed bug)
/// is how you try a change on real history.
///
/// ```gleam
/// let assert Ok(events) = hive.events(bees, "match-42")
/// waggle.fold(events, 0, apply)
/// // -> the state the run for "match-42" has
/// ```
pub fn fold(
  events: List(Logged(event)),
  init: state,
  apply: fn(state, event) -> state,
) -> state {
  fold_logged(events, init, fn(state, logged) { apply(state, logged.event) })
}

/// `fold` with an `apply` that gets the whole envelope.
pub fn fold_logged(
  events: List(Logged(event)),
  init: state,
  apply: fn(state, Logged(event)) -> state,
) -> state {
  let #(state, _) =
    list.fold(events, #(init, set.new()), fn(acc, logged) {
      let #(state, ids) = acc
      case is_new(ids, logged.id) {
        True -> #(apply(state, logged), remember(ids, logged.id))
        False -> acc
      }
    })
  state
}

/// Each event with the state after it, oldest first. A repeated id is
/// skipped, as in `fold`, so every item is a step a run took.
///
/// ```gleam
/// // The events hold 2, 3 and 7.
/// waggle.steps(events, 0, apply)
/// |> list.map(fn(step) { #({ step.0 }.n, step.1) })
/// // -> [#(1, 2), #(2, 5), #(3, 12)]
/// ```
pub fn steps(
  events: List(Logged(event)),
  init: state,
  apply: fn(state, event) -> state,
) -> List(#(Logged(event), state)) {
  steps_logged(events, init, fn(state, logged) { apply(state, logged.event) })
}

/// `steps` with an `apply` that gets the whole envelope.
pub fn steps_logged(
  events: List(Logged(event)),
  init: state,
  apply: fn(state, Logged(event)) -> state,
) -> List(#(Logged(event), state)) {
  let #(_, _, steps) =
    list.fold(events, #(init, set.new(), []), fn(acc, logged) {
      let #(state, ids, steps) = acc
      case is_new(ids, logged.id) {
        True -> {
          let state = apply(state, logged)
          #(state, remember(ids, logged.id), [#(logged, state), ..steps])
        }
        False -> acc
      }
    })
  list.reverse(steps)
}

fn is_new(ids: Set(String), id: String) -> Bool {
  id == "" || !set.contains(ids, id)
}

fn remember(ids: Set(String), id: String) -> Set(String) {
  case id {
    "" -> ids
    _ -> set.insert(ids, id)
  }
}

/// The state after event `n` (the events with an `n` up to it), without
/// starting a run. The same idea as LangGraph's state history, worked out
/// from the events.
///
/// ```gleam
/// // The log holds 2, 3 and 7.
/// waggle.state_at(log, 0, apply, 2)
/// // -> Ok(5)
/// ```
pub fn state_at(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
  n: Int,
) -> Result(state, LogError) {
  use events <- result.map(read(log))
  events
  |> list.filter(fn(logged) { logged.n <= n })
  |> fold(init, apply)
}

/// The state before any event, then after each one.
///
/// ```gleam
/// // The log holds 2, 3 and 7.
/// waggle.history(log, 0, apply)
/// // -> Ok([0, 2, 5, 12])
/// ```
pub fn history(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
) -> Result(List(state), LogError) {
  use events <- result.map(read(log))
  [init, ..list.map(steps(events, init, apply), fn(step) { step.1 })]
}

/// Copy the events of `from` up to event `n` into `to`, envelopes and all. A
/// run started on `to` picks up after event `n`, and whatever it does next
/// leaves `from` alone. Use it to try a different answer at a past step.
///
/// ```gleam
/// let assert Ok(other) = waggle.start_log()
/// let assert Ok(Nil) = waggle.fork(log, 2, other)
/// let assert Ok(retry) = waggle.start(other, 0, apply)
/// ```
pub fn fork(from: Log(event), n: Int, to: Log(event)) -> Result(Nil, LogError) {
  use events <- result.try(read(from))
  events
  |> list.filter(fn(logged) { logged.n <= n })
  |> list.try_each(to.write)
}

// ---------------------------------------------------------------- the run

/// A handle to a running run. Pass it to `append`, `snapshot` and the rest.
pub opaque type Run(state, event) {
  Run(
    subject: Subject(RunMsg(state, event)),
    pid: Pid,
    id: String,
    /// Set for runs in a `waggle/hive`: finds the run that replaced this one,
    /// starting it if needed. The confirmed calls use it to retry once.
    rewake: Option(fn() -> Result(Run(state, event), RunError)),
    /// Told of every piece of work started on the run.
    on_work: fn(Work, Pid) -> Nil,
  )
}

/// The run's process id: to monitor it, link to it, or kill it in a test.
pub fn pid(run: Run(state, event)) -> Pid {
  run.pid
}

/// The run's id: for a run in a `waggle/hive`, the id it was woken for (a
/// `String` id as it is, any other type as Gleam prints it). `""` for a run
/// started with `start`.
pub fn id(run: Run(state, event)) -> String {
  run.id
}

/// How many events the run has folded, its log's replayed events included:
/// the `n` of the last one. Waits up to 5 s.
pub fn n(run: Run(state, event)) -> Result(Int, RunError) {
  use run <- with_rewake(run)
  call_run(run, 5000, Snapshot) |> result.map(fn(snapshot) { snapshot.0 })
}

/// What a `follow` (or `hive.subscribe`) subscriber receives.
///
/// `n` counts the events in the run's log, so the first event ever is
/// `n = 1`. It only grows, across crashes and restarts too, so a subscriber
/// can skip anything with an `n` it has already seen.
pub type Update(state, event) {
  /// One event, in its envelope, and the state after it.
  Applied(logged: Logged(event), state: state)
  /// The state after event `n`, sent when `waggle/hive` attaches the
  /// subscription to the run that replaced a crashed one. The steps between
  /// the last `Applied` you saw and this `n` are folded into `state`, but
  /// weren't sent one by one: the crashed run may have applied them without
  /// sending them. Read the log if you need each event. (A run that stopped
  /// for idleness sent every step first, so the run woken after it just
  /// carries on with `Applied`.)
  Current(n: Int, state: state)
}

/// Why a call on a run, or on a `waggle/hive`, didn't get its answer.
pub type RunError {
  /// The run stopped or crashed before it answered. For an append, the event
  /// may or may not be in the log: it was written if the run got as far as
  /// writing it. Appending again with the same id is safe either way.
  RunDown(reason: String)
  /// No answer in time. The run may still apply the event later; appending
  /// again with the same id is safe.
  NoReply
  /// The run couldn't start: its log couldn't be read, or the replay
  /// crashed or took longer than 10 seconds.
  StartFailed(reason: String)
  /// The log refused the event. It is not in the state.
  LogFailed(LogError)
  /// The `waggle/hive` has stopped.
  HiveStopped
}

type RunMsg(state, event) {
  /// `reply` unset: nobody waits for the answer.
  Append(
    id: String,
    event: event,
    reply: Option(Subject(Result(state, RunError))),
  )
  Snapshot(reply: Subject(#(Int, state)))
  /// `reply` set: answer with the state, atomically with attaching. `reply`
  /// unset: send the follower a `Current` if `announce` is set.
  Follow(
    Follower(state, event),
    reply: Option(Subject(#(Int, state))),
    announce: Bool,
  )
  Unfollow(Subject(Update(state, event)))
  Track(Work)
  CancelAll
  Idle(seen: Int)
}

/// Someone who gets the run's updates. `key` identifies the follower and its
/// owner; `send` delivers an update (to `key`, or for `waggle/hive`
/// projections, to a subject that also says which id it came from).
type Follower(state, event) {
  Follower(
    key: Subject(Update(state, event)),
    send: fn(Update(state, event)) -> Nil,
  )
}

fn plain(subject: Subject(Update(state, event))) -> Follower(state, event) {
  Follower(key: subject, send: process.send(subject, _))
}

type RunState(state, event) {
  RunState(
    self: Subject(RunMsg(state, event)),
    log: Log(event),
    state: state,
    n: Int,
    apply: fn(state, Logged(event)) -> state,
    /// Every id in the log, so a repeat is dropped.
    ids: Set(String),
    works: List(Work),
    followers: List(Follower(state, event)),
    idle_ms: Option(Int),
    seen: Int,
  )
}

/// Start a run, linked to the caller. It replays the whole log through
/// `apply` before it takes new events, so starting a run again after a crash
/// restores its state.
///
/// The replay happens inside the new process and has 10 seconds to finish.
/// To have runs restarted for you, use `waggle/hive`.
///
/// The run is linked to the caller: if one crashes, so does the other. Start
/// runs inside your own supervisor, or use `waggle/hive`, which does that.
///
/// ```gleam
/// let assert Ok(run) = waggle.start(log, 0, apply)
/// let assert Ok(2) = waggle.append_confirmed(run, 2, 1000)
///
/// // Another run on the same log comes back to the same state.
/// let assert Ok(again) = waggle.start(log, 0, apply)
/// waggle.snapshot(again)
/// // -> Ok(2)
/// ```
pub fn start(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
) -> Result(Run(state, event), RunError) {
  start_logged(log, init, fn(state, logged) { apply(state, logged.event) })
}

/// `start` with an `apply` that gets the whole envelope, for a state that
/// needs `at` (when something happened) or `id`.
///
/// ```gleam
/// fn apply(state: Match, logged: waggle.Logged(Event)) -> Match {
///   case logged.event {
///     Answered(..) -> Match(..state, last_answer_at: logged.at)
///     _ -> state
///   }
/// }
///
/// let assert Ok(run) = waggle.start_logged(log, init, apply)
/// ```
pub fn start_logged(
  log: Log(event),
  init: state,
  apply: fn(state, Logged(event)) -> state,
) -> Result(Run(state, event), RunError) {
  start_run(
    log,
    init,
    apply,
    internal.Hooks(
      id: "",
      idle_ms: None,
      rewake: None,
      on_start: fn(_, _) { Nil },
      on_work: fn(_, _) { Nil },
    ),
  )
  |> result.map(fn(started) { { started.data }.0 })
  |> result.map_error(fn(error) { StartFailed(describe_start(error)) })
}

fn describe_start(error: actor.StartError) -> String {
  case error {
    actor.InitTimeout -> "the replay took longer than 10 seconds"
    actor.InitFailed(reason) -> reason
    actor.InitExited(reason) ->
      "crashed while starting: " <> describe_exit(reason)
  }
}

/// Start a run the way `waggle/hive` does.
@internal
pub fn start_run(
  log: Log(event),
  init: state,
  apply: fn(state, Logged(event)) -> state,
  hooks: internal.Hooks(
    Run(state, event),
    internal.Control(#(Int, state), Update(state, event), Work),
    Work,
    RunError,
  ),
) -> actor.StartResult(
  #(
    Run(state, event),
    internal.Control(#(Int, state), Update(state, event), Work),
  ),
) {
  actor.new_with_initialiser(10_000, fn(self) {
    // The replay runs inside the new process, so a supervisor restarting it
    // is never blocked by a long log.
    use contents <- result.map(
      log.read()
      |> result.map_error(fn(error) {
        "couldn't read the log: " <> describe_log_error(error)
      }),
    )
    let #(state, n, ids) = replay(contents, init, apply)
    let run = Run(self, process.self(), hooks.id, hooks.rewake, hooks.on_work)
    let control =
      internal.Control(
        ask: fn(reply) { process.send(self, Snapshot(reply)) },
        attach: fn(key, send, announce) {
          process.send(self, Follow(Follower(key:, send:), None, announce))
        },
        adopt: fn(work) { process.send(self, Track(work)) },
      )
    hooks.on_start(run, control)
    let st =
      RunState(
        self:,
        log:,
        state:,
        n:,
        apply:,
        ids:,
        works: [],
        followers: [],
        idle_ms: hooks.idle_ms,
        seen: 0,
      )
    schedule_idle(st)
    actor.initialised(st) |> actor.returning(#(run, control))
  })
  |> actor.on_message(run_loop)
  |> actor.start
}

// Fold the log, skipping repeated ids. The skipped entries count for the ids
// and the last `n` too.
fn replay(
  contents: Contents(event),
  init: state,
  apply: fn(state, Logged(event)) -> state,
) -> #(state, Int, Set(String)) {
  let #(state, n, ids) =
    list.fold(contents.events, #(init, 0, set.new()), fn(acc, logged) {
      let #(state, n, ids) = acc
      let n = int.max(n, logged.n)
      case is_new(ids, logged.id) {
        True -> #(apply(state, logged), n, remember(ids, logged.id))
        False -> #(state, n, ids)
      }
    })
  list.fold(contents.skipped, #(state, n, ids), fn(acc, skipped) {
    #(acc.0, int.max(acc.1, skipped.n), remember(acc.2, skipped.id))
  })
}

/// A log error as a sentence.
pub fn describe_log_error(error: LogError) -> String {
  case error {
    ReadFailed(reason) -> "read failed: " <> reason
    WriteFailed(reason) -> "write failed: " <> reason
    Undecodable(id:, n:, reason:) ->
      "event "
      <> int.to_string(n)
      <> " ("
      <> id
      <> ") couldn't be decoded: "
      <> reason
  }
}

/// A run error as a sentence, for a log line or an error reply.
pub fn describe_error(error: RunError) -> String {
  case error {
    RunDown(reason) -> "the run went down (" <> reason <> ")"
    NoReply -> "the run didn't answer in time"
    StartFailed(reason) -> "the run couldn't start: " <> reason
    LogFailed(error) ->
      "the log refused the event: " <> describe_log_error(error)
    HiveStopped -> "the hive has stopped"
  }
}

fn schedule_idle(st: RunState(state, event)) -> Nil {
  case st.idle_ms {
    Some(ms) -> {
      process.send_after(st.self, ms, Idle(st.seen))
      Nil
    }
    None -> Nil
  }
}

fn run_loop(
  st: RunState(state, event),
  msg: RunMsg(state, event),
) -> actor.Next(RunState(state, event), RunMsg(state, event)) {
  case msg {
    Idle(seen) ->
      case seen == st.seen, list.any(st.works, is_running) {
        // Nothing has come in since this timer was set, and no work is in
        // flight: stop normally, so the supervisor leaves it stopped.
        True, False -> actor.stop()
        True, True -> {
          schedule_idle(st)
          actor.continue(st)
        }
        False, _ -> actor.continue(st)
      }
    _ -> {
      let st = handle(RunState(..st, seen: st.seen + 1), msg)
      schedule_idle(st)
      actor.continue(st)
    }
  }
}

fn handle(
  st: RunState(state, event),
  msg: RunMsg(state, event),
) -> RunState(state, event) {
  case msg {
    Append(id:, event:, reply:) -> {
      let #(st, answer) = fold_in(st, id, event)
      case reply {
        Some(reply) -> process.send(reply, answer)
        None -> Nil
      }
      st
    }
    Snapshot(reply) -> {
      process.send(reply, #(st.n, st.state))
      st
    }
    Follow(follower, reply, announce) -> {
      // Answered in the same message that attaches the follower, so no step
      // can fall between the state it gets and the first `Applied`.
      case reply, announce {
        Some(reply), _ -> process.send(reply, #(st.n, st.state))
        None, True -> follower.send(Current(st.n, st.state))
        None, False -> Nil
      }
      let others =
        list.filter(st.followers, fn(f) {
          f.key != follower.key && owner_alive(f.key)
        })
      RunState(..st, followers: [follower, ..others])
    }
    Unfollow(key) ->
      RunState(
        ..st,
        followers: list.filter(st.followers, fn(f) { f.key != key }),
      )
    Track(work) ->
      RunState(..st, works: [
        work,
        ..list.filter(st.works, fn(w) { w != work && is_running(w) })
      ])
    CancelAll -> {
      list.each(st.works, ask_to_stop)
      RunState(..st, works: [])
    }
    Idle(_) -> st
  }
}

// Write, then apply: a confirmed event is in the log and in the state. An id
// the run already has is dropped, and the answer is the state as it is.
fn fold_in(
  st: RunState(state, event),
  id: String,
  event: event,
) -> #(RunState(state, event), Result(state, RunError)) {
  case is_new(st.ids, id) {
    False -> #(st, Ok(st.state))
    True -> {
      let logged = Logged(id:, at: now_ms(), n: st.n + 1, event:)
      case st.log.write(logged) {
        Error(error) -> #(st, Error(LogFailed(error)))
        Ok(Nil) -> {
          let state = st.apply(st.state, logged)
          list.each(st.followers, fn(f) { f.send(Applied(logged, state)) })
          let st =
            RunState(..st, state:, n: logged.n, ids: remember(st.ids, id))
          #(st, Ok(state))
        }
      }
    }
  }
}

fn owner_alive(subject: Subject(message)) -> Bool {
  case process.subject_owner(subject) {
    Ok(pid) -> process.is_alive(pid)
    Error(Nil) -> True
  }
}

// Send `make(reply)` and wait for the reply, the process going down (`Some`)
// or the timeout (`None`), whichever comes first. Never panics.
fn call(
  subject: Subject(msg),
  pid: Pid,
  timeout: Int,
  make: fn(Subject(reply)) -> msg,
) -> Result(reply, Option(process.Down)) {
  let reply = process.new_subject()
  let monitor = process.monitor(pid)
  process.send(subject, make(reply))
  let selector =
    process.new_selector()
    |> process.select_map(reply, Ok)
    |> process.select_specific_monitor(monitor, fn(down) { Error(Some(down)) })
  let answer = case process.selector_receive(selector, timeout) {
    Ok(answer) -> answer
    Error(Nil) -> Error(None)
  }
  process.demonitor_process(monitor)
  answer
}

fn call_run(
  run: Run(state, event),
  timeout: Int,
  make: fn(Subject(reply)) -> RunMsg(state, event),
) -> Result(reply, RunError) {
  call(run.subject, run.pid, timeout, make)
  |> result.map_error(fn(why) {
    case why {
      Some(down) -> RunDown(describe_exit(down.reason))
      None -> NoReply
    }
  })
}

fn describe_exit(reason: process.ExitReason) -> String {
  case reason {
    process.Normal -> "stopped"
    process.Killed -> "killed"
    process.Abnormal(reason) -> string.inspect(reason)
  }
}

// Try `call` on the run; if the run is down and belongs to a hive, try once
// more on the run that replaced it.
fn with_rewake(
  run: Run(state, event),
  call: fn(Run(state, event)) -> Result(reply, RunError),
) -> Result(reply, RunError) {
  case call(run), run.rewake {
    Error(RunDown(_)), Some(rewake) -> result.try(rewake(), call)
    answer, _ -> answer
  }
}

/// Add an event without waiting, under a new id. The run writes it to the
/// log, then folds it into state. A `snapshot` after it sees the event,
/// because messages from one process arrive in order.
///
/// This is a plain message: if the run dies at that moment, or the log
/// refuses the event, it is lost and nobody is told. Use `append_confirmed`
/// when that matters.
///
/// ```gleam
/// waggle.append(run, 2)
/// waggle.snapshot(run)
/// // -> Ok(2)
/// ```
pub fn append(run: Run(state, event), event: event) -> Nil {
  process.send(run.subject, Append(new_id(), event, None))
}

/// Add an event under a new id and wait until the run has written it to the
/// log and folded it into state. Returns the state after it.
///
/// - `Ok(state)`: the event is in the log (synced, for `waggle/disk`) and in
///   `state`.
/// - `Error(RunDown(_))`: the run died first. For a run in a `waggle/hive`,
///   this has already been retried once on the run that replaced it, under
///   the same id, so it can't count twice.
/// - `Error(NoReply)`: no answer within `timeout` ms.
/// - `Error(LogFailed(_))`: the log refused it; it is not in the state.
///
/// The id is made here, so calling this again after an error appends a new
/// event. To retry safely, make the id yourself and use `append_with_id`.
///
/// ```gleam
/// let assert Ok(state) = waggle.append_confirmed(run, 2, 5000)
/// ```
pub fn append_confirmed(
  run: Run(state, event),
  event: event,
  timeout: Int,
) -> Result(state, RunError) {
  append_with_id(run, new_id(), event, timeout)
}

/// `append_confirmed` under an id you choose. A run drops an id it already
/// has (in its state or in its log, so across restarts too) and answers
/// `Ok` with its state as it is. That makes any retry safe: after `RunDown`
/// or `NoReply`, append again with the same id, as often as you like, and
/// the event counts once.
///
/// Use an id the event already has (a client's event id, a message id from
/// a queue), or one from `new_id()` kept for the retries. An empty id gets a
/// new one.
///
/// ```gleam
/// let id = waggle.new_id()
/// case waggle.append_with_id(run, id, Answered(5), 1000) {
///   Ok(state) -> Ok(state)
///   // Safe: if the first try landed, this one is dropped.
///   Error(_) -> waggle.append_with_id(run, id, Answered(5), 5000)
/// }
/// ```
pub fn append_with_id(
  run: Run(state, event),
  id: String,
  event: event,
  timeout: Int,
) -> Result(state, RunError) {
  let id = case id {
    "" -> new_id()
    _ -> id
  }
  use run <- with_rewake(run)
  call_run(run, timeout, fn(reply) { Append(id, event, Some(reply)) })
  |> result.flatten
}

/// Read the current state, waiting up to 5 s. The run keeps answering while
/// work is in flight. A run in a `waggle/hive` that is down is retried once
/// on the run that replaced it.
pub fn snapshot(run: Run(state, event)) -> Result(state, RunError) {
  snapshot_within(run, 5000)
}

/// `snapshot`, waiting up to `timeout` ms.
pub fn snapshot_within(
  run: Run(state, event),
  timeout: Int,
) -> Result(state, RunError) {
  use run <- with_rewake(run)
  call_run(run, timeout, Snapshot) |> result.map(fn(snapshot) { snapshot.1 })
}

/// Subscribe and get the current state in one step: returns `#(n, state,
/// updates)`, where `state` is the state after event `n` and `updates`
/// receives an `Applied` for every event after it. Nothing falls between the
/// two. Call it from the process that will receive them. This is waggle's
/// version of LangGraph's streaming.
///
/// The subscription ends when the run stops. Use `hive.subscribe` for one
/// that carries on to the next run for the same id.
///
/// ```gleam
/// let assert Ok(#(n, state, updates)) = waggle.follow(run, 1000)
/// waggle.append(run, 2)
/// process.receive(updates, 1000)
/// // -> Ok(Applied(Logged(n: n + 1, event: 2, ..), state: state + 2))
/// ```
pub fn follow(
  run: Run(state, event),
  timeout: Int,
) -> Result(#(Int, state, Subject(Update(state, event))), RunError) {
  let updates = process.new_subject()
  use #(n, state) <- result.map(follow_into(run, updates, timeout))
  #(n, state, updates)
}

/// `follow`, delivering to a subject you already have: one subject can take
/// the updates of many runs, so a process can wait on all of them with one
/// `process.receive`.
pub fn follow_into(
  run: Run(state, event),
  updates: Subject(Update(state, event)),
  timeout: Int,
) -> Result(#(Int, state), RunError) {
  call_run(run, timeout, fn(reply) {
    Follow(plain(updates), Some(reply), False)
  })
}

/// Stop sending updates to `updates`. Updates already sent stay in the
/// subscriber's mailbox.
pub fn unfollow(
  run: Run(state, event),
  updates: Subject(Update(state, event)),
) -> Nil {
  process.send(run.subject, Unfollow(updates))
}

/// Stop every piece of work this run started and that hasn't finished:
/// `background` work, `race` candidates, `gather` branches and workers. Their results
/// are never appended. Returns at once; the work runs its cleanups as it
/// stops. Use `stop` on a `Work` to wait for that, and `hive.cancel` to reach
/// work started by an earlier run of the same id.
pub fn cancel(run: Run(state, event)) -> Nil {
  process.send(run.subject, CancelAll)
}

// ---------------------------------------------------------------- work

/// Work started by `background`, `race` or `gather`, or a worker's
/// (`work(worker)`): a process that watches it, appends its result, and runs
/// its cleanups if it doesn't finish.
pub opaque type Work {
  Work(pid: Pid)
}

/// How `background_with` work ended without a result.
pub type BackgroundFailure {
  /// The timeout set with `timeout` ran out.
  TimedOut
  /// The work crashed, or was killed by something other than waggle.
  Crashed(reason: String)
}

/// How a worker (`start_worker`) ended without a result.
pub type WorkerFailure {
  /// The timeout set with `timeout` ran out.
  WorkerTimedOut
  /// The worker didn't answer a message within `reply_timeout`.
  ReplyTimedOut
  /// The worker crashed, or was killed by something other than waggle.
  WorkerCrashed(reason: String)
}

/// How a `race_with` ended without a winner.
pub type RaceFailure {
  /// The timeout set with `timeout` ran out.
  RaceTimedOut
  /// Every candidate finished or crashed, and `accept` took none.
  NoneAccepted
}

/// How one `gather_with` branch ended without a result.
pub type BranchFailure {
  /// The gather's timeout ran out with this branch still running.
  BranchTimedOut
  /// The branch crashed.
  BranchCrashed(reason: String)
}

/// Settings for `background_with`, `start_worker`, `race_with` and
/// `gather_with`. Start from `options()`. `failure` is the kind's own
/// failure type: `BackgroundFailure`, `WorkerFailure`, `RaceFailure` or
/// `BranchFailure`.
pub opaque type Options(event, failure) {
  Options(
    timeout: Option(Int),
    reply_timeout: Option(Int),
    on_cancel: fn() -> Nil,
    on_failure: Option(fn(failure) -> event),
  )
}

/// No timeout, no cleanup, and nothing appended when the work fails.
pub fn options() -> Options(event, failure) {
  Options(
    timeout: None,
    reply_timeout: None,
    on_cancel: fn() { Nil },
    on_failure: None,
  )
}

/// Give up after `ms`: the work is killed, its cleanups run, and the
/// `on_failure` event, if any, is appended. For a race or a gather, the time
/// covers the whole of it.
pub fn timeout(
  options: Options(event, failure),
  ms: Int,
) -> Options(event, failure) {
  Options(..options, timeout: Some(ms))
}

/// For `start_worker`: once a message is sent to the worker, it has `ms` to
/// answer by emitting an event (or by finishing). If it doesn't, it is
/// killed as with `timeout`: its cleanups run, and the `on_failure` event,
/// if any, is appended with `ReplyTimedOut`.
///
/// The clock starts with a message sent while none is waiting, and stops at
/// the next event the worker emits; messages sent meanwhile don't restart
/// it. A worker waiting for its next message is never timed out by this:
/// `timeout` limits its whole life. Use it for a turn-based worker (a chat
/// with a model) where each turn must get an answer.
///
/// ```gleam
/// waggle.options()
/// |> waggle.timeout(3_600_000)
/// |> waggle.reply_timeout(45_000)
/// ```
pub fn reply_timeout(
  options: Options(event, WorkerFailure),
  ms: Int,
) -> Options(event, WorkerFailure) {
  Options(..options, reply_timeout: Some(ms))
}

/// Run `cleanup` after the work is stopped (`stop`, `cancel`,
/// `hive.cancel`, `hive.stop`) or killed by its timeout: stop a program it
/// started, remove its temp folder. It runs in the process that watched the
/// work, never in the run. A cleanup that crashes is ignored. To clean up
/// something the work only learns about while it runs (a process id), call
/// `defer_cleanup` from inside the work.
pub fn on_cancel(
  options: Options(event, failure),
  cleanup: fn() -> Nil,
) -> Options(event, failure) {
  Options(..options, on_cancel: cleanup)
}

/// Append `failed(failure)` when the work ends without a result. Never when
/// it is stopped: stopped work appends nothing.
///
/// ```gleam
/// waggle.options()
/// |> waggle.on_failure(fn(failure) {
///   case failure {
///     waggle.TimedOut -> JudgeFailed("timed out")
///     waggle.Crashed(reason) -> JudgeFailed(reason)
///   }
/// })
/// ```
pub fn on_failure(
  options: Options(event, failure),
  failed: fn(failure) -> event,
) -> Options(event, failure) {
  Options(..options, on_failure: Some(failed))
}

/// Called from inside `background`, `race` or `gather` work, or a worker: run
/// `cleanup` if this work doesn't finish, because it is stopped, times out, loses a race
/// or crashes. Use it for things the work only learns while it runs, such as
/// the OS process id of a CLI it started. Does nothing elsewhere.
///
/// ```gleam
/// waggle.background_with(run, fn() {
///   let child = start_the_cli()
///   waggle.defer_cleanup(fn() { kill_os_process(child) })
///   wait_for(child)
/// }, waggle.options() |> waggle.timeout(15_000))
/// ```
pub fn defer_cleanup(cleanup: fn() -> Nil) -> Nil {
  case get_cleanup_hook() {
    Ok(hook) -> hook(cleanup)
    Error(Nil) -> Nil
  }
}

@external(erlang, "waggle_ffi", "put_cleanup_hook")
fn put_cleanup_hook(hook: fn(fn() -> Nil) -> Nil) -> Nil

@external(erlang, "waggle_ffi", "get_cleanup_hook")
fn get_cleanup_hook() -> Result(fn(fn() -> Nil) -> Nil, Nil)

@external(erlang, "waggle_ffi", "run_quietly")
fn run_quietly(f: fn() -> Nil) -> Nil

/// Stop the work and wait until its cleanups have run (5 s at most; then its
/// watcher is killed). Nothing is appended for it, not even its `on_failure`
/// event. Work that has already ended is left as it is.
///
/// ```gleam
/// let work = waggle.background(run, fn() { ask_the_model(question) })
/// // The person moved on: the answer isn't wanted any more.
/// waggle.stop(work)
/// ```
pub fn stop(work: Work) -> Nil {
  stop_all([work])
}

/// `stop` many pieces of work at once, and wait for all of their cleanups.
pub fn stop_all(works: List(Work)) -> Nil {
  let watched = list.map(works, fn(work) { #(work, process.monitor(work.pid)) })
  list.each(works, ask_to_stop)
  let deadline = now_ms() + 5000
  list.each(watched, fn(pair) {
    let #(work, monitor) = pair
    let selector =
      process.new_selector()
      |> process.select_specific_monitor(monitor, fn(_) { Nil })
    case process.selector_receive(selector, int.max(0, deadline - now_ms())) {
      Ok(Nil) -> Nil
      Error(Nil) -> {
        process.kill(work.pid)
        process.demonitor_process(monitor)
      }
    }
  })
}

/// Wait until the work is over: it finished and its result is in the run's
/// state, or it failed and its `on_failure` event (if any) is, or it was
/// stopped. `Error(Nil)` if it is still going after `timeout` ms.
///
/// ```gleam
/// let work = waggle.background(run, fn() { 3 })
/// let assert Ok(Nil) = waggle.await(work, 1000)
/// waggle.snapshot(run)
/// // -> Ok(3)
/// ```
pub fn await(work: Work, timeout: Int) -> Result(Nil, Nil) {
  use <- bool.guard(!is_running(work), Ok(Nil))
  let monitor = process.monitor(work.pid)
  let selector =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
  let answer = process.selector_receive(selector, timeout)
  process.demonitor_process(monitor)
  answer
}

/// Whether the work is still going: not finished, failed or stopped yet.
/// Once it returns `False`, the work's result or failure event (if any) is
/// in the run's state, as after `await`.
///
/// ```gleam
/// case waggle.is_running(work) {
///   True -> "still asking the model"
///   False -> "answered"
/// }
/// ```
pub fn is_running(work: Work) -> Bool {
  process.is_alive(work.pid)
}

// The watcher traps exits, so this reaches it as a message: it stops its
// work and runs the cleanups before it ends.
fn ask_to_stop(work: Work) -> Nil {
  process.send_abnormal_exit(work.pid, "stop")
}

/// How long a watcher waits for the run to confirm a result, per try.
const confirm_ms = 5000

/// How many times a result or an emitted event is tried on a `waggle/hive`
/// run that died or didn't answer, under the same id.
const confirm_tries = 4

type Watched(event, msg) {
  Finished(Pid, event)
  AddCleanup(Pid, fn() -> Nil)
  Exited(process.ExitMessage)
  OutOfTime
  /// A message for a worker, sent to its inbox, to pass on.
  Forward(msg)
  /// The worker emitted an event.
  Emitted
  /// A reply timer ran out; the number says which one.
  ReplyOutOfTime(Int)
}

// Start a watcher, which traps exits, and tell the run (and its hive) about
// it.
fn start_work(run: Run(state, event), watch: fn() -> Nil) -> Work {
  let watcher =
    process.spawn_unlinked(fn() {
      process.trap_exits(True)
      watch()
    })
  let work = Work(watcher)
  process.send(run.subject, Track(work))
  run.on_work(work, watcher)
  work
}

// A worker, linked to the watcher that spawns it: its result goes to
// `results`, the cleanups it defers to `cleanups`.
fn spawn_worker(
  results: Subject(#(Pid, event)),
  cleanups: Subject(#(Pid, fn() -> Nil)),
  work: fn() -> event,
) -> Pid {
  process.spawn(fn() {
    put_cleanup_hook(fn(cleanup) {
      process.send(cleanups, #(process.self(), cleanup))
    })
    process.send(results, #(process.self(), work()))
  })
}

fn watch_selector(
  results: Subject(#(Pid, event)),
  cleanups: Subject(#(Pid, fn() -> Nil)),
  timeout: Option(Int),
) -> process.Selector(Watched(event, msg)) {
  let selector =
    process.new_selector()
    |> process.select_map(results, fn(pair) { Finished(pair.0, pair.1) })
    |> process.select_map(cleanups, fn(pair) { AddCleanup(pair.0, pair.1) })
    |> process.select_trapped_exits(Exited)
  case timeout {
    Some(ms) -> {
      let timer = process.new_subject()
      process.send_after(timer, ms, Nil)
      process.select_map(selector, timer, fn(_) { OutOfTime })
    }
    None -> selector
  }
}

// Append under a new id, confirmed. For a hive run, a try that finds the run
// dead or silent is tried again on the run that replaced it, under the same
// id, so it counts once.
fn confirm(run: Run(state, event), event: event) -> Result(state, RunError) {
  deliver(run, new_id(), event, confirm_tries)
}

fn deliver(
  run: Run(state, event),
  id: String,
  event: event,
  tries: Int,
) -> Result(state, RunError) {
  case append_with_id(run, id, event, confirm_ms), run.rewake {
    Error(RunDown(_)), Some(_) | Error(NoReply), Some(_) if tries > 1 -> {
      process.sleep(10)
      deliver(run, id, event, tries - 1)
    }
    answer, _ -> answer
  }
}

fn fail(
  run: Run(state, event),
  options: Options(event, failure),
  failure: failure,
) -> Nil {
  case options.on_failure {
    Some(failed) -> {
      let _ = confirm(run, failed(failure))
      Nil
    }
    None -> Nil
  }
}

/// Run slow work in its own process. The run keeps answering snapshots
/// meanwhile. When the work finishes, its result is appended (confirmed, so
/// a result for a `waggle/hive` run that crashed meanwhile goes to the run
/// that replaced it). If the work crashes, only its own process dies and
/// nothing is appended.
///
/// The same as `background_with(run, work, options())`.
///
/// Put a model call here, never in `apply`: its answer becomes an event, so
/// a replay reads the answer from the log instead of asking again.
///
/// ```gleam
/// waggle.background(run, fn() {
///   let answer = ask_the_model(question)
///   ModelAnswered(question: question.id, answer:)
/// })
/// ```
pub fn background(run: Run(state, event), work: fn() -> event) -> Work {
  background_with(run, work, options())
}

/// `background` with a timeout, cleanup and a failure event.
///
/// ```gleam
/// waggle.background_with(
///   run,
///   fn() { ask_the_model(question) },
///   waggle.options()
///     |> waggle.timeout(15_000)
///     |> waggle.on_cancel(fn() { remove_temp_folder() })
///     |> waggle.on_failure(fn(failure) {
///       case failure {
///         waggle.TimedOut -> ModelFailed("timed out")
///         waggle.Crashed(reason) -> ModelFailed(reason)
///       }
///     }),
/// )
/// ```
pub fn background_with(
  run: Run(state, event),
  work: fn() -> event,
  options: Options(event, BackgroundFailure),
) -> Work {
  use <- start_work(run)
  let results = process.new_subject()
  let cleanups = process.new_subject()
  let worker = spawn_worker(results, cleanups, work)
  let selector = watch_selector(results, cleanups, options.timeout)
  watch_background(Bg(
    run:,
    worker:,
    selector:,
    cleanups:,
    deferred: [],
    options:,
    // No reply timer is ever set: `reply_timeout` takes worker options only.
    failures: Failures(
      timed_out: TimedOut,
      reply_timed_out: TimedOut,
      crashed: Crashed,
    ),
    inbox: None,
    reply_timer: process.new_subject(),
    armed: None,
  ))
}

/// Work that takes messages while it runs: started by `start_worker`, sent
/// messages with `send`, stopped with `stop(work(worker))`.
pub opaque type Worker(msg) {
  Worker(work: Work, inbox: Subject(msg))
}

/// Start long-lived work that takes messages, such as a chat with a model
/// CLI that stays open across turns. `work` gets two things:
///
/// - `inbox`: the subject the messages sent with `send` arrive on, in the
///   order they were sent. It belongs to the work's process, so use it with
///   `process.receive` or in a `process.Selector` with other things the work
///   waits on (`waggle/process` output, timers).
/// - `emit`: append an event now, before the work is over, such as each
///   reply in a chat. It is confirmed like the final result: it returns once
///   the event is in the log and the state, with the state after it, and for
///   a `waggle/hive` run it carries on to the run that replaced one that
///   crashed. Events emitted by one worker reach the run in the order it
///   emitted them, and before its final result.
///
/// Whatever `work` returns is appended when it ends, as for
/// `background_with`, with the same options: `timeout` for its whole life,
/// `reply_timeout` for each message, `on_cancel`, `on_failure`. `defer_cleanup`
/// works inside it.
///
/// The worker outlives the run that started it: if a `waggle/hive` run
/// crashes and is replaced, the worker keeps going, its `emit` and its
/// result go to the new run, and the new run counts it as its own (so it
/// doesn't stop for idleness while the worker is busy, and `waggle.cancel`
/// on it reaches the worker). Stop one worker with `stop(work(worker))`,
/// every piece of work of an id with `hive.cancel`.
///
/// ```gleam
/// let coach =
///   waggle.start_worker(
///     run,
///     fn(turns, emit) { coach_loop(turns, emit) },
///     waggle.options() |> waggle.reply_timeout(45_000),
///   )
/// waggle.send(coach, Turn("How do I start?"))
/// // later
/// waggle.stop(waggle.work(coach))
/// ```
pub fn start_worker(
  run: Run(state, event),
  work: fn(Subject(msg), fn(event) -> Result(state, RunError)) -> event,
  options: Options(event, WorkerFailure),
) -> Worker(msg) {
  let handoff = process.new_subject()
  let watching =
    start_work(run, fn() {
      // The watcher takes the messages and passes them on, so it sees each
      // one before the worker can answer it: that is what the reply timer
      // needs. Handing the inbox over is the first thing it does.
      let inbox = process.new_subject()
      process.send(handoff, inbox)
      let results = process.new_subject()
      let cleanups = process.new_subject()
      let emitted = process.new_subject()
      let inboxes = process.new_subject()
      let worker =
        spawn_worker(results, cleanups, fn() {
          let own = process.new_subject()
          process.send(inboxes, own)
          work(own, fn(event) {
            let answer = confirm(run, event)
            process.send(emitted, Nil)
            answer
          })
        })
      case process.receive(inboxes, 5000) {
        Error(Nil) -> process.kill(worker)
        Ok(own) -> {
          let reply_timer = process.new_subject()
          let selector =
            watch_selector(results, cleanups, options.timeout)
            |> process.select_map(inbox, Forward)
            |> process.select_map(emitted, fn(_) { Emitted })
            |> process.select_map(reply_timer, ReplyOutOfTime)
          watch_background(Bg(
            run:,
            worker:,
            selector:,
            cleanups:,
            deferred: [],
            options:,
            failures: Failures(
              timed_out: WorkerTimedOut,
              reply_timed_out: ReplyTimedOut,
              crashed: WorkerCrashed,
            ),
            inbox: Some(own),
            reply_timer:,
            armed: None,
          ))
        }
      }
    })
  let monitor = process.monitor(watching.pid)
  let inbox =
    process.new_selector()
    |> process.select(handoff)
    |> process.select_specific_monitor(monitor, fn(_) { gone_subject() })
    |> process.selector_receive_forever
  process.demonitor_process(monitor)
  Worker(work: watching, inbox:)
}

// A subject whose owner has already ended: messages sent to it go nowhere.
// For a worker whose watcher was killed before it could hand over its
// inbox.
fn gone_subject() -> Subject(msg) {
  let back = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() { process.send(back, process.new_subject()) })
  let assert Ok(subject) = process.receive(back, 5000)
  let _ = pid
  subject
}

/// Send `msg` to the worker. It arrives on the worker's inbox, after every
/// message sent before it. A worker that has ended drops it.
pub fn send(worker: Worker(msg), msg: msg) -> Nil {
  process.send(worker.inbox, msg)
}

/// The worker's inbox as a plain subject, for code that sends with
/// `process.send`. The same as `send`.
pub fn inbox(worker: Worker(msg)) -> Subject(msg) {
  worker.inbox
}

/// The worker as `Work`: to `stop` it, `await` it or keep it in a list with
/// other work.
pub fn work(worker: Worker(msg)) -> Work {
  worker.work
}

// What the watcher of `background_with` or `start_worker` work keeps.
type Bg(state, event, msg, failure) {
  Bg(
    run: Run(state, event),
    worker: Pid,
    selector: process.Selector(Watched(event, msg)),
    cleanups: Subject(#(Pid, fn() -> Nil)),
    deferred: List(#(Pid, fn() -> Nil)),
    options: Options(event, failure),
    failures: Failures(failure),
    /// A worker's own inbox, where messages are passed on to.
    inbox: Option(Subject(msg)),
    reply_timer: Subject(Int),
    /// The reply timer running, by number; none while no message waits.
    armed: Option(Int),
  )
}

// The failures of one kind of work, `BackgroundFailure` or
// `WorkerFailure`, for the watcher they share.
type Failures(failure) {
  Failures(
    timed_out: failure,
    reply_timed_out: failure,
    crashed: fn(String) -> failure,
  )
}

fn watch_background(bg: Bg(state, event, msg, failure)) -> Nil {
  case process.selector_receive_forever(bg.selector) {
    Finished(_, event) -> {
      let _ = confirm(bg.run, event)
      Nil
    }
    AddCleanup(pid, cleanup) ->
      watch_background(Bg(..bg, deferred: [#(pid, cleanup), ..bg.deferred]))
    Forward(msg) -> {
      case bg.inbox {
        Some(inbox) -> process.send(inbox, msg)
        None -> Nil
      }
      watch_background(case bg.armed, bg.options.reply_timeout {
        None, Some(ms) -> {
          let number = unique()
          process.send_after(bg.reply_timer, ms, number)
          Bg(..bg, armed: Some(number))
        }
        _, _ -> bg
      })
    }
    Emitted -> watch_background(Bg(..bg, armed: None))
    ReplyOutOfTime(number) if bg.armed == Some(number) -> {
      kill_workers([bg.worker], bg.cleanups, bg.deferred)
      run_quietly(bg.options.on_cancel)
      fail(bg.run, bg.options, bg.failures.reply_timed_out)
    }
    // A timer stopped by an emit since.
    ReplyOutOfTime(_) -> watch_background(bg)
    OutOfTime -> {
      kill_workers([bg.worker], bg.cleanups, bg.deferred)
      run_quietly(bg.options.on_cancel)
      fail(bg.run, bg.options, bg.failures.timed_out)
    }
    Exited(process.ExitMessage(pid:, reason:)) if pid == bg.worker ->
      case reason {
        // The result was sent before the exit, so it is handled already.
        process.Normal -> watch_background(bg)
        _ -> {
          run_cleanups([bg.worker], bg.deferred)
          fail(bg.run, bg.options, bg.failures.crashed(describe_exit(reason)))
        }
      }
    // An exit signal from anyone else is a request to stop.
    Exited(_) -> {
      kill_workers([bg.worker], bg.cleanups, bg.deferred)
      run_quietly(bg.options.on_cancel)
    }
  }
}

@external(erlang, "erlang", "unique_integer")
fn unique() -> Int

// Kill the workers, wait for each to be gone (so every cleanup it deferred
// has arrived), then run their cleanups.
fn kill_workers(
  workers: List(Pid),
  cleanups: Subject(#(Pid, fn() -> Nil)),
  deferred: List(#(Pid, fn() -> Nil)),
) -> Nil {
  list.each(workers, process.kill)
  let deferred = reap(workers, cleanups, deferred)
  run_cleanups(workers, deferred)
}

fn reap(
  waiting: List(Pid),
  cleanups: Subject(#(Pid, fn() -> Nil)),
  deferred: List(#(Pid, fn() -> Nil)),
) -> List(#(Pid, fn() -> Nil)) {
  case waiting {
    [] -> deferred
    _ -> {
      let selector =
        process.new_selector()
        |> process.select_map(cleanups, fn(pair) { AddCleanup(pair.0, pair.1) })
        |> process.select_trapped_exits(Exited)
      case process.selector_receive(selector, 5000) {
        Ok(AddCleanup(pid, cleanup)) ->
          reap(waiting, cleanups, [#(pid, cleanup), ..deferred])
        Ok(Exited(process.ExitMessage(pid:, ..))) ->
          reap(list.filter(waiting, fn(p) { p != pid }), cleanups, deferred)
        Ok(_) -> reap(waiting, cleanups, deferred)
        Error(Nil) -> deferred
      }
    }
  }
}

// Run the cleanups deferred by these workers, oldest first.
fn run_cleanups(
  workers: List(Pid),
  deferred: List(#(Pid, fn() -> Nil)),
) -> Nil {
  deferred
  |> list.reverse
  |> list.each(fn(pair) {
    case list.contains(workers, pair.0) {
      True -> run_quietly(pair.1)
      False -> Nil
    }
  })
}

/// Start every candidate at once. The first result that `accept` allows is
/// appended (confirmed, as in `background`), and the remaining candidates
/// are killed. A candidate that crashes counts as rejected at once. If none
/// is accepted, nothing is appended, so record that yourself if it matters.
///
/// The race waits as long as its candidates take; give it a limit with
/// `race_with` and `timeout`. The same as `race_with(run, candidates, accept,
/// options())`.
///
/// ```gleam
/// // Ask a small model and a big one; keep whichever is sure first.
/// waggle.race(
///   run,
///   [fn() { ask_small(question) }, fn() { ask_big(question) }],
///   fn(answer) { answer.p >=. 0.8 },
/// )
/// ```
pub fn race(
  run: Run(state, event),
  candidates: List(fn() -> event),
  accept: fn(event) -> Bool,
) -> Work {
  race_with(run, candidates, accept, options())
}

/// `race` with a timeout, cleanup and a failure event. A deadline can also
/// be a candidate of its own, one that sleeps and returns a default answer.
///
/// `on_cancel` runs when the race is stopped or times out. Cleanups a
/// candidate deferred with `defer_cleanup` run whenever that candidate is
/// killed (it lost, was stopped or timed out) or crashed.
///
/// ```gleam
/// waggle.race_with(
///   run,
///   [fn() { ask_the_judge(turn) }],
///   fn(_) { True },
///   waggle.options()
///     |> waggle.timeout(60_000)
///     |> waggle.on_failure(fn(_) { JudgeSkipped }),
/// )
/// ```
pub fn race_with(
  run: Run(state, event),
  candidates: List(fn() -> event),
  accept: fn(event) -> Bool,
  options: Options(event, RaceFailure),
) -> Work {
  use <- start_work(run)
  let results = process.new_subject()
  let cleanups = process.new_subject()
  let pids = list.map(candidates, spawn_worker(results, cleanups, _))
  let selector = watch_selector(results, cleanups, options.timeout)
  watch_race(run, Pack(pids, pids, cleanups, [], selector), accept, options)
}

// The workers of a race or a gather, and what the watcher keeps about them.
type Pack(event) {
  Pack(
    all: List(Pid),
    running: List(Pid),
    cleanups: Subject(#(Pid, fn() -> Nil)),
    deferred: List(#(Pid, fn() -> Nil)),
    selector: process.Selector(Watched(event, Nil)),
  )
}

fn without(pack: Pack(event), pid: Pid) -> Pack(event) {
  Pack(..pack, running: list.filter(pack.running, fn(p) { p != pid }))
}

fn watch_race(
  run: Run(state, event),
  race: Pack(event),
  accept: fn(event) -> Bool,
  options: Options(event, RaceFailure),
) -> Nil {
  case race.running {
    [] -> fail(run, options, NoneAccepted)
    _ ->
      case process.selector_receive_forever(race.selector) {
        Finished(pid, event) -> {
          let race = without(race, pid)
          case accept(event) {
            True -> {
              list.each(race.running, process.kill)
              let _ = confirm(run, event)
              kill_workers(race.running, race.cleanups, race.deferred)
            }
            False -> watch_race(run, race, accept, options)
          }
        }
        AddCleanup(pid, cleanup) ->
          watch_race(
            run,
            Pack(..race, deferred: [#(pid, cleanup), ..race.deferred]),
            accept,
            options,
          )
        // Only workers take messages.
        Forward(_) | Emitted | ReplyOutOfTime(_) ->
          watch_race(run, race, accept, options)
        OutOfTime -> {
          kill_workers(race.running, race.cleanups, race.deferred)
          run_quietly(options.on_cancel)
          fail(run, options, RaceTimedOut)
        }
        Exited(process.ExitMessage(pid:, reason:)) ->
          case list.contains(race.all, pid), reason {
            // Its result came first and was handled.
            True, process.Normal -> watch_race(run, race, accept, options)
            // Crashed: rejected now, not when some timer runs out.
            True, _ -> {
              run_cleanups([pid], race.deferred)
              watch_race(run, without(race, pid), accept, options)
            }
            // An exit signal from anyone else is a request to stop.
            False, _ -> {
              kill_workers(race.running, race.cleanups, race.deferred)
              run_quietly(options.on_cancel)
            }
          }
      }
  }
}

/// Start every branch at once and append each result as it lands. A branch
/// that crashes appends `failed(reason)` instead, so one bad branch never
/// leaves the run waiting. When every branch is in, `done` is appended.
/// Stopped branches append nothing, and neither does `done`. Every append
/// is confirmed, as in `background`.
///
/// This is the map-reduce shape LangGraph builds with `Send`: `apply` sees
/// each result, then `done`, and can combine them there.
///
/// ```gleam
/// waggle.gather(
///   run,
///   list.map(documents, fn(doc) { fn() { Summarised(summarise(doc)) } }),
///   fn(reason) { SummaryFailed(reason) },
///   AllSummarised,
/// )
/// ```
pub fn gather(
  run: Run(state, event),
  branches: List(fn() -> event),
  failed: fn(String) -> event,
  done: event,
) -> Work {
  gather_with(
    run,
    branches,
    done,
    options()
      |> on_failure(fn(failure) {
        case failure {
          BranchCrashed(reason) -> failed(reason)
          // No timeout was set, so no branch can time out.
          BranchTimedOut -> failed("timed out")
        }
      }),
  )
}

/// `gather` with a timeout and cleanup. A branch that fails appends
/// `on_failure`'s event, if set: `BranchCrashed` when it crashes, and
/// `BranchTimedOut` for each branch still running when the timeout runs out.
/// `done` comes last either way. A stopped gather appends nothing more.
///
/// ```gleam
/// waggle.gather_with(
///   run,
///   list.map(documents, fn(doc) { fn() { Summarised(summarise(doc)) } }),
///   AllSummarised,
///   waggle.options()
///     |> waggle.timeout(30_000)
///     |> waggle.on_failure(fn(failure) {
///       case failure {
///         waggle.BranchTimedOut -> SummaryFailed("timed out")
///         waggle.BranchCrashed(reason) -> SummaryFailed(reason)
///       }
///     }),
/// )
/// ```
pub fn gather_with(
  run: Run(state, event),
  branches: List(fn() -> event),
  done: event,
  options: Options(event, BranchFailure),
) -> Work {
  use <- start_work(run)
  // Branches hand their results to the watcher, which appends them, so
  // every result reaches the run before `done` does.
  let results = process.new_subject()
  let cleanups = process.new_subject()
  let pids = list.map(branches, spawn_worker(results, cleanups, _))
  let selector = watch_selector(results, cleanups, options.timeout)
  watch_gather(run, Pack(pids, pids, cleanups, [], selector), done, options)
}

fn watch_gather(
  run: Run(state, event),
  gather: Pack(event),
  done: event,
  options: Options(event, BranchFailure),
) -> Nil {
  case gather.running {
    [] -> {
      let _ = confirm(run, done)
      Nil
    }
    _ ->
      case process.selector_receive_forever(gather.selector) {
        Finished(pid, event) -> {
          let _ = confirm(run, event)
          watch_gather(run, without(gather, pid), done, options)
        }
        AddCleanup(pid, cleanup) ->
          watch_gather(
            run,
            Pack(..gather, deferred: [#(pid, cleanup), ..gather.deferred]),
            done,
            options,
          )
        // Only workers take messages.
        Forward(_) | Emitted | ReplyOutOfTime(_) ->
          watch_gather(run, gather, done, options)
        OutOfTime -> {
          kill_workers(gather.running, gather.cleanups, gather.deferred)
          run_quietly(options.on_cancel)
          list.each(gather.running, fn(_) { fail(run, options, BranchTimedOut) })
          let _ = confirm(run, done)
          Nil
        }
        Exited(process.ExitMessage(pid:, reason:)) ->
          case list.contains(gather.all, pid), reason {
            // A normal exit comes after the branch's result, which was
            // handled.
            True, process.Normal -> watch_gather(run, gather, done, options)
            True, _ ->
              case list.contains(gather.running, pid) {
                True -> {
                  run_cleanups([pid], gather.deferred)
                  fail(run, options, BranchCrashed(describe_exit(reason)))
                  watch_gather(run, without(gather, pid), done, options)
                }
                False -> watch_gather(run, gather, done, options)
              }
            // An exit signal from anyone else is a request to stop.
            False, _ -> {
              kill_workers(gather.running, gather.cleanups, gather.deferred)
              run_quietly(options.on_cancel)
            }
          }
      }
  }
}

// ---------------------------------------------------------------- logging

/// Send the Erlang logger's output to stderr instead of stdout.
///
/// A program started with `erl -noshell` (what `gleam run` and escripts do)
/// prints OTP's reports, such as a run crashing or the hive's supervisor
/// restarting it, on stdout. waggle can't stop those reports: they come from
/// OTP itself. If stdout carries your program's output (a line protocol,
/// JSON), call this once at startup so the reports go to stderr.
///
/// ```gleam
/// pub fn main() {
///   waggle.log_to_stderr()
///   // ...
/// }
/// ```
@external(erlang, "waggle_ffi", "log_to_stderr")
pub fn log_to_stderr() -> Nil
