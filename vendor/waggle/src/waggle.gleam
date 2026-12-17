//// Agent runs as BEAM processes.
////
//// A run is a process that holds some state. The state changes only through
//// events, which a pure function folds in one at a time:
//// `apply(state, event) -> state`. Every event also goes to the run's log, so
//// a run that dies can be started again and replay the log back to the same
//// state.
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
////   waggle.append(run, 2)
////   waggle.background(run, fn() { 3 })  // runs in its own process
////
////   waggle.snapshot(run)  // 2 now, 5 once the background work lands
//// }
//// ```
////
//// - `append_confirmed` waits until the event is logged and applied, and
////   says so if the run died instead.
//// - `waggle/hive` keeps one run per id under a supervisor, starts each run
////   on demand and stops it when idle. Its subscriptions last across
////   restarts.
//// - `waggle/disk` keeps logs in files.
//// - The guides cover the rest: getting started, rules for `apply`, and how
////   waggle lines up with LangGraph.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string

// ---------------------------------------------------------------- logs

/// Where a run's events are kept. `read` returns every event, oldest first.
/// `write` adds one at the end.
///
/// Any pair of functions works, so a log can live anywhere: in memory
/// (`start_log`), in a file (`waggle/disk`), or in a database or a stream you
/// write yourself. A run is the only writer to its log.
pub type Log(event) {
  Log(read: fn() -> List(event), write: fn(event) -> Nil)
}

type LogMsg(key, event) {
  LogWrite(key, event)
  LogRead(key, reply: Subject(List(event)))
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
pub fn start_log() -> Result(Log(event), actor.StartError) {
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
pub fn start_logs() -> Result(fn(key) -> Log(event), actor.StartError) {
  use started <- result.map(
    actor.new(dict.new())
    |> actor.on_message(logs_loop)
    |> actor.start,
  )
  let store = started.data
  fn(key) {
    Log(
      read: fn() { process.call(store, 5000, LogRead(key, _)) },
      write: fn(event) { process.send(store, LogWrite(key, event)) },
    )
  }
}

fn logs_loop(
  logs: Dict(key, List(event)),
  msg: LogMsg(key, event),
) -> actor.Next(Dict(key, List(event)), LogMsg(key, event)) {
  case msg {
    LogWrite(key, event) ->
      actor.continue(
        dict.upsert(logs, key, fn(events) {
          [event, ..option.unwrap(events, [])]
        }),
      )
    LogRead(key, reply) -> {
      let events = dict.get(logs, key) |> result.unwrap([])
      process.send(reply, list.reverse(events))
      actor.continue(logs)
    }
  }
}

// ---------------------------------------------------------------- time travel

/// The state after the first `n` events, without starting a run. The same
/// idea as LangGraph's state history, worked out from the events.
///
/// ```gleam
/// // The log holds 2, 3 and 7.
/// waggle.state_at(log, 0, apply, 2)
/// // -> 5
/// ```
pub fn state_at(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
  n: Int,
) -> state {
  log.read() |> list.take(n) |> list.fold(init, apply)
}

/// The state before any event, then after each one: item `n` is
/// `state_at(log, init, apply, n)`.
///
/// ```gleam
/// // The log holds 2, 3 and 7.
/// waggle.history(log, 0, apply)
/// // -> [0, 2, 5, 12]
/// ```
pub fn history(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
) -> List(state) {
  [init, ..list.scan(log.read(), init, apply)]
}

/// Copy the first `n` events of `from` into `to`. A run started on `to` picks
/// up from step `n`, and whatever it does next leaves `from` alone. Use it to
/// try a different answer at a past step.
///
/// ```gleam
/// let assert Ok(other) = waggle.start_log()
/// waggle.fork(log, 2, other)
/// let assert Ok(retry) = waggle.start(other, 0, apply)
/// ```
pub fn fork(from: Log(event), n: Int, to: Log(event)) -> Nil {
  from.read() |> list.take(n) |> list.each(to.write)
}

// ---------------------------------------------------------------- the run

/// A handle to a running run. Pass it to `append`, `snapshot` and the rest.
pub opaque type Run(state, event) {
  Run(
    subject: Subject(RunMsg(state, event)),
    pid: Pid,
    /// Set for runs in a `waggle/hive`: finds the run that replaced this one,
    /// starting it if needed. The confirmed calls use it to retry once.
    rewake: Option(fn() -> Result(Run(state, event), actor.StartError)),
  )
}

/// The run's process id: to monitor it, link to it, or kill it in a test.
pub fn pid(run: Run(state, event)) -> Pid {
  run.pid
}

/// Ask the run for its state, replying to `reply`. `waggle/hive` uses this to
/// wait on either the answer or the run going down.
@internal
pub fn ask_snapshot(run: Run(state, event), reply: Subject(state)) -> Nil {
  process.send(run.subject, Snapshot(reply))
}

/// One step, as a `subscribe` subscriber sees it: the event and the state
/// after it.
pub type Step(state, event) {
  Step(event: event, state: state)
}

/// What a `follow` (or `hive.subscribe`) subscriber receives.
///
/// `n` counts the events the run has folded since its log began, the
/// replayed ones included, so the first event ever is `n = 1`. It only grows,
/// across crashes and restarts too, so a subscriber can skip anything with an
/// `n` it has already seen.
pub type Update(state, event) {
  /// One event and the state after it.
  Applied(n: Int, event: event, state: state)
  /// The state after `n` events, sent when `waggle/hive` attaches the
  /// subscription to the run that replaced a crashed one. The steps between
  /// the last `Applied` you saw and this `n` are folded into `state`, but
  /// weren't sent one by one: the crashed run may have applied them without
  /// sending them. Read the log if you need each event. (A run that stopped
  /// for idleness sent every step first, so the run woken after it just
  /// carries on with `Applied`.)
  Current(n: Int, state: state)
}

/// Why a confirmed call (`append_confirmed`, `follow`, `snapshot_within`,
/// and their `waggle/hive` versions) didn't get its answer.
pub type RunError {
  /// The run stopped or crashed before it answered. For an append, the event
  /// may or may not be in the log: it was written if the run got as far as
  /// writing it. See `append_confirmed`.
  RunDown(reason: String)
  /// The run didn't answer in time. It may still apply the event later.
  NoReply
  /// `waggle/hive` couldn't start the run for the id, or the hive has stopped.
  NotStarted(actor.StartError)
}

/// Messages the run process understands.
@internal
pub type RunMsg(state, event) {
  Append(event)
  AppendConfirmed(event, reply: Subject(state))
  Snapshot(reply: Subject(state))
  Subscribe(Subject(Step(state, event)))
  /// `reply` set: answer with the state, atomically with attaching. `reply`
  /// unset: send the subscriber a `Current` if `announce` is set.
  Follow(
    Subject(Update(state, event)),
    reply: Option(Subject(#(Int, state))),
    announce: Bool,
  )
  Unfollow(Subject(Update(state, event)))
  Track(Pid, stop: fn() -> Nil)
  CancelAll
  Idle(seen: Int)
}

type Tracked {
  Tracked(pid: Pid, stop: fn() -> Nil)
}

type RunState(state, event) {
  RunState(
    self: Subject(RunMsg(state, event)),
    log: Log(event),
    state: state,
    n: Int,
    apply: fn(state, event) -> state,
    workers: List(Tracked),
    subscribers: List(Subject(Step(state, event))),
    followers: List(Subject(Update(state, event))),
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
/// waggle.append(run, 2)
///
/// // Another run on the same log comes back to the same state.
/// let assert Ok(again) = waggle.start(log, 0, apply)
/// waggle.snapshot(again)
/// // -> 2
/// ```
pub fn start(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
) -> Result(Run(state, event), actor.StartError) {
  start_run(log, init, apply, None, None, fn(_) { Nil })
  |> result.map(fn(started) { started.data })
}

/// Start a run the way `waggle/hive` does: it stops by itself after `idle_ms`
/// with no messages and no work in flight, `rewake` finds its replacement,
/// and `on_start` sees it before it takes any message.
@internal
pub fn start_run(
  log: Log(event),
  init: state,
  apply: fn(state, event) -> state,
  idle_ms: Option(Int),
  rewake: Option(fn() -> Result(Run(state, event), actor.StartError)),
  on_start: fn(Run(state, event)) -> Nil,
) -> actor.StartResult(Run(state, event)) {
  actor.new_with_initialiser(10_000, fn(self) {
    // The replay runs inside the new process, so a supervisor restarting it
    // is never blocked by a long log.
    let #(state, n) =
      list.fold(log.read(), #(init, 0), fn(acc, event) {
        #(apply(acc.0, event), acc.1 + 1)
      })
    let run = Run(self, process.self(), rewake)
    on_start(run)
    let st = RunState(self, log, state, n, apply, [], [], [], idle_ms, 0)
    schedule_idle(st)
    actor.initialised(st) |> actor.returning(run) |> Ok
  })
  |> actor.on_message(run_loop)
  |> actor.start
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
      case
        seen == st.seen,
        list.any(st.workers, fn(w) { process.is_alive(w.pid) })
      {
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
    Append(event) -> fold_in(st, event)
    AppendConfirmed(event, reply) -> {
      // Written and applied before the reply: a confirmed event is in the
      // log and in the state.
      let st = fold_in(st, event)
      process.send(reply, st.state)
      st
    }
    Snapshot(reply) -> {
      process.send(reply, st.state)
      st
    }
    Subscribe(subscriber) ->
      RunState(..st, subscribers: [subscriber, ..st.subscribers])
    Follow(follower, reply, announce) -> {
      // Answered in the same message that attaches the follower, so no step
      // can fall between the state it gets and the first `Applied`.
      case reply, announce {
        Some(reply), _ -> process.send(reply, #(st.n, st.state))
        None, True -> process.send(follower, Current(st.n, st.state))
        None, False -> Nil
      }
      let others =
        list.filter(st.followers, fn(f) { f != follower && owner_alive(f) })
      RunState(..st, followers: [follower, ..others])
    }
    Unfollow(follower) ->
      RunState(
        ..st,
        followers: list.filter(st.followers, fn(f) { f != follower }),
      )
    Track(pid, stop) ->
      RunState(..st, workers: [
        Tracked(pid, stop),
        ..list.filter(st.workers, fn(w) { process.is_alive(w.pid) })
      ])
    CancelAll -> {
      list.each(st.workers, fn(w) { w.stop() })
      RunState(..st, workers: [])
    }
    Idle(_) -> st
  }
}

fn fold_in(st: RunState(state, event), event: event) -> RunState(state, event) {
  st.log.write(event)
  let state = st.apply(st.state, event)
  let n = st.n + 1
  list.each(st.subscribers, process.send(_, Step(event, state)))
  list.each(st.followers, process.send(_, Applied(n, event, state)))
  RunState(..st, state:, n:)
}

fn owner_alive(subject: Subject(message)) -> Bool {
  case process.subject_owner(subject) {
    Ok(pid) -> process.is_alive(pid)
    Error(Nil) -> True
  }
}

// Send `make(reply)` to the run and wait for the reply, the run going down,
// or the timeout, whichever comes first. Never panics.
fn call_run(
  run: Run(state, event),
  timeout: Int,
  make: fn(Subject(reply)) -> RunMsg(state, event),
) -> Result(reply, RunError) {
  let reply = process.new_subject()
  let monitor = process.monitor(run.pid)
  process.send(run.subject, make(reply))
  let selector =
    process.new_selector()
    |> process.select_map(reply, Ok)
    |> process.select_specific_monitor(monitor, fn(down) {
      Error(RunDown(describe_down(down)))
    })
  let answer = case process.selector_receive(selector, timeout) {
    Ok(answer) -> answer
    Error(Nil) -> Error(NoReply)
  }
  process.demonitor_process(monitor)
  answer
}

fn describe_down(down: process.Down) -> String {
  case down.reason {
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
    Error(RunDown(_)), Some(rewake) ->
      case rewake() {
        Ok(next) -> call(next)
        Error(error) -> Error(NotStarted(error))
      }
    answer, _ -> answer
  }
}

/// Add an event without waiting. The run writes it to the log, then folds it
/// into state. A `snapshot` after it sees the event, because messages from
/// one process arrive in order.
///
/// This is a plain message: if the run dies at that moment, the event is
/// lost and nobody is told. Use `append_confirmed` when that matters.
///
/// ```gleam
/// waggle.append(run, 2)
/// waggle.snapshot(run)
/// // -> 2
/// ```
pub fn append(run: Run(state, event), event: event) -> Nil {
  process.send(run.subject, Append(event))
}

/// Add an event and wait until the run has written it to the log and folded
/// it into state. Returns the state after it.
///
/// - `Ok(state)`: the event is in the log (synced, for `waggle/disk`) and in
///   `state`.
/// - `Error(RunDown(_))`: the run died first. For a run in a `waggle/hive`,
///   this has already been retried once on the run that replaced it, so this
///   error means the retry failed too.
/// - `Error(NoReply)`: no answer within `timeout` ms. Not retried, because
///   the run may still apply the event.
///
/// A run that dies after writing the event but before answering leaves the
/// event in the log, and the retry writes it again. If an event must count
/// once, give it an id and have `apply` skip ids it has seen (see the "Rules
/// for apply" guide). Without that, an `Error` doesn't mean the event is
/// absent, and a retry can count it twice.
///
/// ```gleam
/// let assert Ok(state) = waggle.append_confirmed(run, 2, 5000)
/// ```
pub fn append_confirmed(
  run: Run(state, event),
  event: event,
  timeout: Int,
) -> Result(state, RunError) {
  use run <- with_rewake(run)
  call_run(run, timeout, AppendConfirmed(event, _))
}

/// Read the current state. The run keeps answering while work is in flight.
/// Panics if the run doesn't answer within 1 second; `snapshot_within`
/// returns an error instead.
pub fn snapshot(run: Run(state, event)) -> state {
  process.call(run.subject, 1000, Snapshot)
}

/// Read the current state, waiting up to `timeout` ms. Never panics. A run in
/// a `waggle/hive` that is down is retried once on the run that replaced it.
pub fn snapshot_within(
  run: Run(state, event),
  timeout: Int,
) -> Result(state, RunError) {
  use run <- with_rewake(run)
  call_run(run, timeout, Snapshot)
}

/// Get every step from now on: the event and the state after it, in order.
/// Call it from the process that will receive them. This is waggle's version
/// of LangGraph's streaming.
///
/// This sends a message and returns at once, so steps that other processes
/// append before it lands aren't sent, and a run that restarts forgets its
/// subscribers. `follow` returns the state it starts from, and
/// `hive.subscribe` survives restarts.
///
/// ```gleam
/// let steps = waggle.subscribe(run)
/// waggle.append(run, 2)
/// process.receive(steps, 1000)
/// // -> Ok(Step(event: 2, state: 2))
/// ```
pub fn subscribe(run: Run(state, event)) -> Subject(Step(state, event)) {
  let steps = process.new_subject()
  process.send(run.subject, Subscribe(steps))
  steps
}

/// Subscribe and get the current state in one step: returns `#(n, state,
/// updates)`, where `state` is the state after `n` events and `updates`
/// receives an `Applied` for event `n + 1` and every one after it. Nothing
/// falls between the two. Call it from the process that will receive them.
///
/// The subscription ends when the run stops. Use `hive.subscribe` for one
/// that carries on to the next run for the same id.
///
/// ```gleam
/// let assert Ok(#(n, state, updates)) = waggle.follow(run, 1000)
/// waggle.append(run, 2)
/// process.receive(updates, 1000)
/// // -> Ok(Applied(n: n + 1, event: 2, state: state + 2))
/// ```
pub fn follow(
  run: Run(state, event),
  timeout: Int,
) -> Result(#(Int, state, Subject(Update(state, event))), RunError) {
  let updates = process.new_subject()
  use #(n, state) <- result.map(follow_into(run, updates, timeout))
  #(n, state, updates)
}

/// `follow`, delivering to a subject the caller already has.
@internal
pub fn follow_into(
  run: Run(state, event),
  updates: Subject(Update(state, event)),
  timeout: Int,
) -> Result(#(Int, state), RunError) {
  call_run(run, timeout, fn(reply) { Follow(updates, Some(reply), False) })
}

/// Attach a follower without waiting. With `announce`, the run sends it a
/// `Current` first.
@internal
pub fn attach(
  run: Run(state, event),
  updates: Subject(Update(state, event)),
  announce: Bool,
) -> Nil {
  process.send(run.subject, Follow(updates, None, announce))
}

/// Stop sending `Applied` to `updates`.
@internal
pub fn detach(
  run: Run(state, event),
  updates: Subject(Update(state, event)),
) -> Nil {
  process.send(run.subject, Unfollow(updates))
}

/// Stop every background process this run started and has not finished:
/// `background` work, `race` candidates and `gather` branches. Their results
/// are never appended.
///
/// Killing a process doesn't stop programs it started outside the BEAM, such
/// as a CLI it runs. Give `background_with` or `race_with` an `on_cancel`, or
/// call `defer_cleanup` from inside the work, to stop those too: cancelled
/// work runs its cleanups before it ends.
pub fn cancel(run: Run(state, event)) -> Nil {
  process.send(run.subject, CancelAll)
}

// ---------------------------------------------------------------- work

/// Settings for `background_with` and `race_with`. Start from `options()`.
pub opaque type Options(event) {
  Options(
    timeout: Option(Int),
    on_cancel: fn() -> Nil,
    on_failure: Option(fn(Ending) -> event),
  )
}

/// How work ended without a result.
pub type Ending {
  /// `cancel` was called on the run.
  Cancelled
  /// The timeout set with `timeout` ran out.
  TimedOut
  /// The work crashed (`background_with` only; in a race a crashed
  /// candidate counts as rejected).
  Crashed(reason: String)
  /// Every race candidate finished or crashed, and `accept` took none.
  NoneAccepted
}

/// No timeout, no cleanup, and nothing appended when the work fails.
pub fn options() -> Options(event) {
  Options(timeout: None, on_cancel: fn() { Nil }, on_failure: None)
}

/// Give up after `ms`: the work is killed, its cleanups run, and the
/// `on_failure` event, if any, is appended with `TimedOut`. For a race, the
/// time covers the whole race.
pub fn timeout(options: Options(event), ms: Int) -> Options(event) {
  Options(..options, timeout: Some(ms))
}

/// Run `cleanup` after the work is killed by `cancel` or by its timeout:
/// stop a program it started, remove its temp folder. It runs in the process
/// that watched the work, never in the run. A cleanup that crashes is
/// ignored. To clean up something the work only learns about while it runs
/// (a process id), call `defer_cleanup` from inside the work.
pub fn on_cancel(
  options: Options(event),
  cleanup: fn() -> Nil,
) -> Options(event) {
  Options(..options, on_cancel: cleanup)
}

/// Append `failed(ending)` when the work ends without a result: on
/// `TimedOut`, `Crashed(reason)` (`background_with`) or `NoneAccepted`
/// (`race_with`). Never on `Cancelled`: cancelled work appends nothing.
pub fn on_failure(
  options: Options(event),
  failed: fn(Ending) -> event,
) -> Options(event) {
  Options(..options, on_failure: Some(failed))
}

/// Called from inside `background_with` or `race_with` work: run `cleanup` if
/// this work doesn't finish, because it is cancelled, times out, loses a race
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

/// How long a watcher waits for the run to confirm a result.
const confirm_ms = 5000

/// Run slow work in its own process. The run keeps answering snapshots
/// meanwhile. When the work finishes, its result is appended with
/// `append_confirmed`, so a result for a `waggle/hive` run that crashed
/// meanwhile goes to the run that replaced it. If the work crashes, only its
/// own process dies and nothing is appended.
///
/// The same as `background_with(run, work, options())`. Returns the process
/// that watches the work; killing it kills the work too.
///
/// Put a model call here, never in `apply`: its answer becomes an event, so
/// a replay reads the answer from the log instead of asking again.
///
/// ```gleam
/// waggle.background(run, fn() {
///   let answer = ask_the_model(question)
///   ModelAnswered(id: question.id, answer:)
/// })
/// ```
pub fn background(run: Run(state, event), work: fn() -> event) -> Pid {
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
///     |> waggle.on_failure(fn(ending) { ModelFailed(string.inspect(ending)) }),
/// )
/// ```
pub fn background_with(
  run: Run(state, event),
  work: fn() -> event,
  options: Options(event),
) -> Pid {
  let watcher =
    process.spawn_unlinked(fn() {
      process.trap_exits(True)
      let results = process.new_subject()
      let cleanups = process.new_subject()
      let worker =
        process.spawn(fn() {
          put_cleanup_hook(fn(cleanup) {
            process.send(cleanups, #(process.self(), cleanup))
          })
          process.send(results, work())
        })
      let selector =
        watch_selector(cleanups, options.timeout)
        |> process.select_map(results, fn(event) { Finished(worker, event) })
      watch_background(run, worker, selector, cleanups, [], options)
    })
  process.send(run.subject, Track(watcher, fn() { ask_to_stop(watcher) }))
  watcher
}

type Watched(event) {
  Finished(Pid, event)
  AddCleanup(Pid, fn() -> Nil)
  Exited(process.ExitMessage)
  OutOfTime
}

fn watch_selector(
  cleanups: Subject(#(Pid, fn() -> Nil)),
  timeout: Option(Int),
) -> process.Selector(Watched(event)) {
  let selector =
    process.new_selector()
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

// `cancel` reaches a watcher as an exit signal, which it traps: it then stops
// its work and runs the cleanups before it ends.
fn ask_to_stop(watcher: Pid) -> Nil {
  process.send_abnormal_exit(watcher, "cancel")
}

fn watch_background(
  run: Run(state, event),
  worker: Pid,
  selector: process.Selector(Watched(event)),
  cleanups: Subject(#(Pid, fn() -> Nil)),
  deferred: List(#(Pid, fn() -> Nil)),
  options: Options(event),
) -> Nil {
  case process.selector_receive_forever(selector) {
    Finished(_, event) -> {
      let _ = append_confirmed(run, event, confirm_ms)
      Nil
    }
    AddCleanup(pid, cleanup) ->
      watch_background(
        run,
        worker,
        selector,
        cleanups,
        [#(pid, cleanup), ..deferred],
        options,
      )
    OutOfTime -> {
      stop_all([worker], cleanups, deferred)
      run_quietly(options.on_cancel)
      fail(run, options, TimedOut)
    }
    Exited(process.ExitMessage(pid:, reason:)) if pid == worker ->
      case reason {
        // The result was sent before the exit, so it is handled already.
        process.Normal ->
          watch_background(run, worker, selector, cleanups, deferred, options)
        process.Killed -> run_cleanups([worker], deferred)
        process.Abnormal(why) -> {
          run_cleanups([worker], deferred)
          fail(run, options, Crashed(string.inspect(why)))
        }
      }
    // An exit signal from anyone else is `cancel`.
    Exited(_) -> {
      stop_all([worker], cleanups, deferred)
      run_quietly(options.on_cancel)
    }
  }
}

fn fail(
  run: Run(state, event),
  options: Options(event),
  ending: Ending,
) -> Nil {
  case options.on_failure {
    Some(failed) -> {
      let _ = append_confirmed(run, failed(ending), confirm_ms)
      Nil
    }
    None -> Nil
  }
}

// Kill the workers, wait for each to be gone (so every cleanup it deferred
// has arrived), then run their cleanups.
fn stop_all(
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
/// The race as a whole has 60 seconds; then every candidate still running is
/// killed. The same as `race_with(run, candidates, accept, options() |>
/// timeout(60_000))`. Returns the process that watches the race; `cancel`
/// stops it.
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
) -> Pid {
  race_with(run, candidates, accept, options() |> timeout(60_000))
}

/// `race` with a timeout, cleanup and a failure event. With no timeout the
/// race waits as long as its candidates take. A deadline can also be a
/// candidate of its own, one that sleeps and returns a default answer.
///
/// `on_cancel` runs when the race is cancelled or times out. Cleanups a
/// candidate deferred with `defer_cleanup` run whenever that candidate is
/// killed (it lost, was cancelled or timed out) or crashed.
///
/// ```gleam
/// waggle.race_with(
///   run,
///   [fn() { ask_the_judge(turn) }],
///   fn(_) { True },
///   waggle.options()
///     |> waggle.timeout(15_000)
///     |> waggle.on_failure(fn(_) { JudgeSkipped }),
/// )
/// ```
pub fn race_with(
  run: Run(state, event),
  candidates: List(fn() -> event),
  accept: fn(event) -> Bool,
  options: Options(event),
) -> Pid {
  let watcher =
    process.spawn_unlinked(fn() {
      process.trap_exits(True)
      let results = process.new_subject()
      let cleanups = process.new_subject()
      let pids =
        list.map(candidates, fn(work) {
          process.spawn(fn() {
            put_cleanup_hook(fn(cleanup) {
              process.send(cleanups, #(process.self(), cleanup))
            })
            process.send(results, #(process.self(), work()))
          })
        })
      let selector =
        watch_selector(cleanups, options.timeout)
        |> process.select_map(results, fn(pair) { Finished(pair.0, pair.1) })
      watch_race(run, Race(pids, pids, cleanups, [], selector), accept, options)
    })
  process.send(run.subject, Track(watcher, fn() { ask_to_stop(watcher) }))
  watcher
}

type Race(event) {
  Race(
    all: List(Pid),
    running: List(Pid),
    cleanups: Subject(#(Pid, fn() -> Nil)),
    deferred: List(#(Pid, fn() -> Nil)),
    selector: process.Selector(Watched(event)),
  )
}

fn watch_race(
  run: Run(state, event),
  race: Race(event),
  accept: fn(event) -> Bool,
  options: Options(event),
) -> Nil {
  case race.running {
    [] -> fail(run, options, NoneAccepted)
    _ ->
      case process.selector_receive_forever(race.selector) {
        Finished(pid, event) -> {
          let running = list.filter(race.running, fn(p) { p != pid })
          case accept(event) {
            True -> {
              list.each(running, process.kill)
              let _ = append_confirmed(run, event, confirm_ms)
              stop_all(running, race.cleanups, race.deferred)
            }
            False -> watch_race(run, Race(..race, running:), accept, options)
          }
        }
        AddCleanup(pid, cleanup) ->
          watch_race(
            run,
            Race(..race, deferred: [#(pid, cleanup), ..race.deferred]),
            accept,
            options,
          )
        OutOfTime -> {
          stop_all(race.running, race.cleanups, race.deferred)
          run_quietly(options.on_cancel)
          fail(run, options, TimedOut)
        }
        Exited(process.ExitMessage(pid:, reason:)) ->
          case list.contains(race.all, pid), reason {
            // Its result came first and was handled.
            True, process.Normal -> watch_race(run, race, accept, options)
            // Crashed: rejected now, not when some timer runs out.
            True, _ -> {
              run_cleanups([pid], race.deferred)
              let running = list.filter(race.running, fn(p) { p != pid })
              watch_race(run, Race(..race, running:), accept, options)
            }
            // An exit signal from anyone else is `cancel`.
            False, _ -> {
              stop_all(race.running, race.cleanups, race.deferred)
              run_quietly(options.on_cancel)
            }
          }
      }
  }
}

/// Start every branch at once and append each result as it lands. A branch
/// that crashes appends `failed(reason)` instead, so one bad branch never
/// leaves the run waiting. When every branch is in, `done` is appended.
/// Branches killed by `cancel` append nothing, and neither does `done`.
/// Every append is confirmed, as in `background`.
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
) -> Pid {
  let coordinator =
    process.spawn_unlinked(fn() {
      // Branches hand their results to this process, which appends them, so
      // every result reaches the run before `done` does.
      let results = process.new_subject()
      let pids =
        list.map(branches, fn(work) {
          let pid =
            process.spawn_unlinked(fn() {
              process.send(results, #(process.self(), work()))
            })
          process.send(run.subject, Track(pid, fn() { process.kill(pid) }))
          process.monitor(pid)
          pid
        })
      let selector =
        process.new_selector()
        |> process.select_map(results, Landed)
        |> process.select_monitors(Fell)
      case wait_for_all(run, selector, pids, failed) {
        True -> confirm(run, done)
        False -> Nil
      }
    })
  process.send(
    run.subject,
    Track(coordinator, fn() { process.kill(coordinator) }),
  )
  coordinator
}

fn confirm(run: Run(state, event), event: event) -> Nil {
  let _ = append_confirmed(run, event, confirm_ms)
  Nil
}

type Branch(event) {
  Landed(#(Pid, event))
  Fell(process.Down)
}

// Returns False when a branch was cancelled.
fn wait_for_all(
  run: Run(state, event),
  selector: process.Selector(Branch(event)),
  waiting: List(Pid),
  failed: fn(String) -> event,
) -> Bool {
  case waiting {
    [] -> True
    _ ->
      case process.selector_receive_forever(selector) {
        Landed(#(pid, event)) -> {
          confirm(run, event)
          wait_for_all(
            run,
            selector,
            list.filter(waiting, fn(p) { p != pid }),
            failed,
          )
        }
        Fell(process.ProcessDown(reason: process.Killed, ..)) -> False
        Fell(process.ProcessDown(pid:, reason: process.Abnormal(why), ..)) ->
          case list.contains(waiting, pid) {
            True -> {
              confirm(run, failed(string.inspect(why)))
              wait_for_all(
                run,
                selector,
                list.filter(waiting, fn(p) { p != pid }),
                failed,
              )
            }
            False -> wait_for_all(run, selector, waiting, failed)
          }
        // A normal exit comes after the branch's result, which was handled.
        Fell(_) -> wait_for_all(run, selector, waiting, failed)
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
