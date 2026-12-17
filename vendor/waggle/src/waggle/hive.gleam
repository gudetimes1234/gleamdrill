//// Many runs, one per id, the way LangGraph keeps one thread per
//// `thread_id`.
////
//// - **On demand.** A run starts the first time its id is woken, and replays
////   its log. An id that is asleep costs no process and no memory.
//// - **Idle stop.** A run stops by itself after a while with no messages and
////   no work in flight (60 seconds unless you set `idle_after`). The next
////   event for its id starts it again.
//// - **Supervised.** Runs live under an OTP supervisor. A run that crashes is
////   started again on its own and replays its log back to the same state.
////   The other runs keep going. Callers that wake a run while it restarts
////   wait for the new one.
//// - **One run per id.** The hive starts at most one run for an id, so one
////   process writes to each log.
//// - **Confirmed appends.** `append` returns once the event is in the log
////   and the state, and retries once on the next run if the run died.
//// - **Lasting subscriptions.** `subscribe` keeps going across crashes and
////   idle stops: the hive attaches it to each new run for the id.
////
//// ```gleam
//// import waggle
//// import waggle/disk
//// import waggle/hive
////
//// pub fn main() {
////   // One log file per id under ./runs.
////   let assert Ok(bees) =
////     hive.new(disk.logs("runs"), fn(_id) { 0 }, apply)
////     |> hive.idle_after(30_000)
////     |> hive.start
////
////   let assert Ok(5) = hive.append(bees, "match-42", 5)
////   hive.get(bees, "match-42")
////   // -> Ok(5), also after a crash or a restart of the program
//// }
//// ```

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Monitor, type Pid, type Subject}
import gleam/list
import gleam/option.{Some}
import gleam/otp/actor
import gleam/otp/factory_supervisor as factory
import gleam/result
import waggle.{type Log, type Run, type RunError, type Update}

/// How to start a hive. Make one with `new`.
pub opaque type Config(id, state, event) {
  Config(
    logs: fn(id) -> Log(event),
    init: fn(id) -> state,
    apply: fn(state, event) -> state,
    idle_ms: Int,
    intensity: Int,
    period: Int,
  )
}

/// A hive whose runs read their logs from `logs`, start from `init(id)` and
/// fold events with `apply`. Runs stop after 60 s idle. The supervisor gives up
/// after 100 restarts in 5 s, across all runs; change that with
/// `restart_tolerance`.
///
/// `logs` is `waggle.start_logs()` for memory or `disk.logs(dir)` for files.
///
/// ```gleam
/// hive.new(disk.logs("runs"), match.init, match.apply)
/// ```
pub fn new(
  logs: fn(id) -> Log(event),
  init: fn(id) -> state,
  apply: fn(state, event) -> state,
) -> Config(id, state, event) {
  Config(logs, init, apply, idle_ms: 60_000, intensity: 100, period: 5)
}

/// Stop a run after `ms` with no messages and no work in flight.
pub fn idle_after(
  config: Config(id, state, event),
  ms: Int,
) -> Config(id, state, event) {
  Config(..config, idle_ms: ms)
}

/// How many restarts, across all runs, the supervisor allows within `period`
/// seconds before it gives up. Giving up stops the hive and every run in it;
/// the process that started the hive carries on (see `start`), and calls on
/// the stopped hive return errors.
///
/// A run whose `apply` crashes on an event in its log crashes again on every
/// replay, so it uses up the restarts quickly. Keep the limit low to find
/// that sooner, or high if many runs crash for reasons that pass.
///
/// ```gleam
/// hive.new(logs, init, apply)
/// |> hive.restart_tolerance(intensity: 10, period: 60)
/// ```
pub fn restart_tolerance(
  config: Config(id, state, event),
  intensity intensity: Int,
  period period: Int,
) -> Config(id, state, event) {
  Config(..config, intensity:, period:)
}

/// A running hive.
pub opaque type Hive(id, state, event) {
  Hive(
    registry: Subject(Msg(id, state, event)),
    registry_pid: Pid,
    supervisor: factory.Supervisor(id, Run(state, event)),
    supervisor_pid: Pid,
  )
}

type Entry(state, event) {
  Live(run: Run(state, event), monitor: Monitor)
  /// Crashed; the supervisor is starting it again. Callers wait here.
  Restarting(
    waiting: List(Subject(Result(Run(state, event), actor.StartError))),
  )
}

type Msg(id, state, event) {
  Wake(id, reply: Subject(Result(Run(state, event), actor.StartError)))
  Register(id, Run(state, event))
  Down(process.Down)
  SetSupervisor(factory.Supervisor(id, Run(state, event)))
  Follow(id, Subject(Update(state, event)), reply: Subject(Nil))
  Unfollow(id, Subject(Update(state, event)))
}

type Registry(id, state, event) {
  Registry(
    entries: Dict(id, Entry(state, event)),
    supervisor: Result(factory.Supervisor(id, Run(state, event)), Nil),
    /// Lasting subscriptions per id, attached to every new run for the id.
    followers: Dict(id, List(Subject(Update(state, event)))),
  )
}

/// Start the hive: a registry of runs and the supervisor they run under.
///
/// The hive is not linked to the caller. If the supervisor gives up (see
/// `restart_tolerance`), the hive stops and the caller carries on: `wake`,
/// `append`, `get` and `subscribe` return errors from then on, and
/// `is_running` returns `False`. The other way round, a caller that crashes
/// or is killed takes the hive down with it, as a link would; a caller that
/// returns normally leaves the hive running.
pub fn start(
  config: Config(id, state, event),
) -> Result(Hive(id, state, event), actor.StartError) {
  let owner = process.self()
  let handoff = process.new_subject()
  // The keeper owns the registry and the supervisor (both linked to it), so
  // when the supervisor gives up, the keeper and the registry go with it, and
  // the caller doesn't.
  let keeper =
    process.spawn_unlinked(fn() {
      let started = start_parts(config)
      process.send(handoff, started)
      case started {
        Ok(_) -> keep(owner)
        Error(_) -> Nil
      }
    })
  let monitor = process.monitor(keeper)
  let selector =
    process.new_selector()
    |> process.select(handoff)
    |> process.select_specific_monitor(monitor, fn(down) {
      Error(actor.InitExited(down.reason))
    })
  let started = case process.selector_receive(selector, 10_000) {
    Ok(started) -> started
    Error(Nil) -> Error(actor.InitTimeout)
  }
  process.demonitor_process(monitor)
  started
}

fn keep(owner: Pid) -> Nil {
  let monitor = process.monitor(owner)
  let selector =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down.reason })
  case process.selector_receive_forever(selector) {
    process.Normal -> process.sleep_forever()
    _ -> exit_shutdown()
  }
}

@external(erlang, "waggle_ffi", "exit_shutdown")
fn exit_shutdown() -> Nil

fn start_parts(
  config: Config(id, state, event),
) -> Result(Hive(id, state, event), actor.StartError) {
  use registry <- result.try(
    actor.new_with_initialiser(1000, fn(self) {
      let selector =
        process.new_selector()
        |> process.select(self)
        |> process.select_monitors(Down)
      Registry(dict.new(), Error(Nil), dict.new())
      |> actor.initialised
      |> actor.selecting(selector)
      |> actor.returning(self)
      |> Ok
    })
    |> actor.on_message(registry_loop)
    |> actor.start,
  )
  let registry_pid = registry.pid
  let registry = registry.data

  use supervisor <- result.map(
    factory.worker_child(fn(id) {
      waggle.start_run(
        config.logs(id),
        config.init(id),
        config.apply,
        Some(config.idle_ms),
        // A confirmed call that finds this run down asks the hive for the
        // run that replaced it.
        Some(fn() { wake_with(registry, registry_pid, id) }),
        // Every start, the supervisor's restarts included, tells the registry
        // where the run for this id now lives.
        fn(run) { process.send(registry, Register(id, run)) },
      )
    })
    |> factory.restart_tolerance(
      intensity: config.intensity,
      period: config.period,
    )
    |> factory.start,
  )
  process.send(registry, SetSupervisor(supervisor.data))
  Hive(registry, registry_pid, supervisor.data, supervisor.pid)
}

/// The run for `id`: the one already awake, or a new one that has replayed
/// the id's log. A run woken here won't stop for idleness for at least the
/// hive's idle time.
///
/// Waits up to 10 seconds (a long log takes a while to replay), then returns
/// `Error(InitTimeout)`. Returns `Error(InitFailed(_))` once the hive has
/// stopped.
///
/// ```gleam
/// let assert Ok(run) = hive.wake(bees, "match-42")
/// waggle.background(run, fn() { ask_the_model("match-42") })
/// ```
pub fn wake(
  hive: Hive(id, state, event),
  id: id,
) -> Result(Run(state, event), actor.StartError) {
  wake_with(hive.registry, hive.registry_pid, id)
}

fn wake_with(
  registry: Subject(Msg(id, state, event)),
  registry_pid: Pid,
  id: id,
) -> Result(Run(state, event), actor.StartError) {
  case call_registry(registry, registry_pid, 10_000, Wake(id, _)) {
    Ok(answer) -> answer
    Error(error) -> Error(error)
  }
}

fn call_registry(
  registry: Subject(Msg(id, state, event)),
  registry_pid: Pid,
  timeout: Int,
  make: fn(Subject(reply)) -> Msg(id, state, event),
) -> Result(reply, actor.StartError) {
  let reply = process.new_subject()
  let monitor = process.monitor(registry_pid)
  process.send(registry, make(reply))
  let selector =
    process.new_selector()
    |> process.select_map(reply, Ok)
    |> process.select_specific_monitor(monitor, fn(_) {
      Error(actor.InitFailed("the hive has stopped"))
    })
  let answer = case process.selector_receive(selector, timeout) {
    Ok(answer) -> answer
    Error(Nil) -> Error(actor.InitTimeout)
  }
  process.demonitor_process(monitor)
  answer
}

/// Wake the run for `id`, append `event` to it, and wait until it is in the
/// log and the state: `waggle.append_confirmed` with a 5 s timeout. Returns
/// the state after the event.
///
/// If the run dies before it confirms, the hive's next run for the id gets
/// the event once more. A run that died after writing the event leaves it in
/// the log, so that retry can write it twice: give events ids and have
/// `apply` skip ids it has seen when an event must count once.
///
/// ```gleam
/// let assert Ok(5) = hive.append(bees, "match-42", 5)
/// ```
pub fn append(
  hive: Hive(id, state, event),
  id: id,
  event: event,
) -> Result(state, RunError) {
  use run <- result.try(wake(hive, id) |> result.map_error(waggle.NotStarted))
  waggle.append_confirmed(run, event, 5000)
}

/// The current state for `id`, waking its run if needed. Retries once on the
/// next run if the run dies before it answers.
pub fn get(hive: Hive(id, state, event), id: id) -> Result(state, RunError) {
  use run <- result.try(wake(hive, id) |> result.map_error(waggle.NotStarted))
  waggle.snapshot_within(run, 5000)
}

/// Subscribe to `id` for as long as the calling process lives, or until
/// `unsubscribe`. Returns `#(n, state, updates)` as `waggle.follow` does:
/// the state after `n` events, and a subject that gets an `Applied` for every
/// event after it.
///
/// The hive keeps the subscription, not the run, and attaches it to every
/// new run for the id before that run takes any event. A run woken after an
/// idle stop carries on with `Applied` where the old one ended. A run that
/// replaced a crashed one first sends `Current(n, state)`: a step the crashed
/// run applied but never sent is folded into it. Skip any update whose `n`
/// you've already seen.
///
/// ```gleam
/// let assert Ok(#(_n, _state, updates)) = hive.subscribe(bees, "match-42")
/// let assert Ok(_) = hive.append(bees, "match-42", 5)
/// process.receive(updates, 1000)
/// // -> Ok(Applied(n: 1, event: 5, state: 5))
/// ```
pub fn subscribe(
  hive: Hive(id, state, event),
  id: id,
) -> Result(#(Int, state, Subject(Update(state, event))), RunError) {
  let updates = process.new_subject()
  use Nil <- result.try(
    call_registry(hive.registry, hive.registry_pid, 5000, Follow(id, updates, _))
    |> result.map_error(waggle.NotStarted),
  )
  use #(n, state) <- result.map(attach_now(hive, id, updates, 1))
  #(n, state, updates)
}

fn attach_now(
  hive: Hive(id, state, event),
  id: id,
  updates: Subject(Update(state, event)),
  attempt: Int,
) -> Result(#(Int, state), RunError) {
  use run <- result.try(wake(hive, id) |> result.map_error(waggle.NotStarted))
  case waggle.follow_into(run, updates, 5000) {
    // The run died before it answered. The hive attaches the subscription to
    // the next run anyway; this asks that run for the state to return.
    Error(waggle.RunDown(_)) if attempt < 2 ->
      attach_now(hive, id, updates, attempt + 1)
    answer -> answer
  }
}

/// End a subscription made with `subscribe`. Updates already sent stay in
/// the subscriber's mailbox.
pub fn unsubscribe(
  hive: Hive(id, state, event),
  id: id,
  updates: Subject(Update(state, event)),
) -> Nil {
  process.send(hive.registry, Unfollow(id, updates))
}

/// How many runs are awake right now. Runs that have stopped for idleness
/// aren't counted. 0 once the hive has stopped.
pub fn awake(hive: Hive(id, state, event)) -> Int {
  case rescue(fn() { factory.count_children(hive.supervisor) }) {
    Ok(count) -> count
    Error(_) -> 0
  }
}

@external(erlang, "waggle_ffi", "rescue")
fn rescue(f: fn() -> a) -> Result(a, String)

/// Whether the hive is still running. It stops when its supervisor gives up
/// (see `restart_tolerance`) or when the process that started it crashes.
pub fn is_running(hive: Hive(id, state, event)) -> Bool {
  process.is_alive(hive.registry_pid) && process.is_alive(hive.supervisor_pid)
}

fn registry_loop(
  reg: Registry(id, state, event),
  msg: Msg(id, state, event),
) -> actor.Next(Registry(id, state, event), Msg(id, state, event)) {
  case msg {
    SetSupervisor(supervisor) ->
      actor.continue(Registry(..reg, supervisor: Ok(supervisor)))
    Wake(id, reply) -> actor.continue(wake_run(reg, id, reply))
    Register(id, run) -> actor.continue(register(reg, id, run))
    Down(down) -> actor.continue(went_down(reg, down))
    Follow(id, updates, reply) -> {
      // Watch the subscriber, so its subscription goes when it does.
      case process.subject_owner(updates) {
        Ok(owner) -> {
          process.monitor(owner)
          Nil
        }
        Error(Nil) -> Nil
      }
      let followers =
        dict.upsert(reg.followers, id, fn(existing) {
          [updates, ..option.unwrap(existing, [])]
        })
      process.send(reply, Nil)
      actor.continue(Registry(..reg, followers:))
    }
    Unfollow(id, updates) -> {
      case dict.get(reg.entries, id) {
        Ok(Live(run, ..)) -> waggle.detach(run, updates)
        _ -> Nil
      }
      actor.continue(remove_follower(reg, id, updates))
    }
  }
}

fn remove_follower(
  reg: Registry(id, state, event),
  id: id,
  updates: Subject(Update(state, event)),
) -> Registry(id, state, event) {
  let left =
    dict.get(reg.followers, id)
    |> result.unwrap([])
    |> list.filter(fn(f) { f != updates })
  let followers = case left {
    [] -> dict.delete(reg.followers, id)
    _ -> dict.insert(reg.followers, id, left)
  }
  Registry(..reg, followers:)
}

// Hand the id's lasting subscriptions to a run that has just started. The
// registry does this before anyone else learns of the run, so the run gets
// them before any event from a caller.
//
// `announce` is set for a run that replaced a crashed one, which may have
// applied steps it never sent: the new run sends its state first.
fn attach_followers(
  reg: Registry(id, state, event),
  id: id,
  run: Run(state, event),
  announce: Bool,
) -> Nil {
  dict.get(reg.followers, id)
  |> result.unwrap([])
  |> list.each(waggle.attach(run, _, announce))
}

fn wake_run(
  reg: Registry(id, state, event),
  id: id,
  reply: Subject(Result(Run(state, event), actor.StartError)),
) -> Registry(id, state, event) {
  case dict.get(reg.entries, id) {
    Ok(Live(run, monitor)) ->
      case touch(run, monitor) {
        Ok(Nil) -> {
          process.send(reply, Ok(run))
          reg
        }
        // It stopped before it could answer. Its Down message was taken out
        // of the mailbox by `touch`, so handle it here, then try again.
        Error(down) -> wake_run(went_down(reg, down), id, reply)
      }
    Ok(Restarting(waiting)) -> set(reg, id, Restarting([reply, ..waiting]))
    Error(Nil) -> {
      let assert Ok(supervisor) = reg.supervisor
      case factory.start_child(supervisor, id) {
        Ok(started) -> {
          attach_followers(reg, id, started.data, False)
          process.send(reply, Ok(started.data))
          set(reg, id, Live(started.data, process.monitor(started.pid)))
        }
        Error(error) -> {
          process.send(reply, Error(error))
          reg
        }
      }
    }
  }
}

// Ask the run for a snapshot. Any message resets its idle timer, so a run
// that answers stays awake for the hive's idle time from now.
fn touch(
  run: Run(state, event),
  monitor: Monitor,
) -> Result(Nil, process.Down) {
  let reply = process.new_subject()
  waggle.ask_snapshot(run, reply)
  let selector =
    process.new_selector()
    |> process.select_map(reply, fn(_) { Ok(Nil) })
    |> process.select_specific_monitor(monitor, Error)
  case process.selector_receive(selector, 5000) {
    Ok(answer) -> answer
    // Alive but stuck. Treat it as awake: the caller's own call will time out
    // if it really is stuck.
    Error(Nil) -> Ok(Nil)
  }
}

fn register(
  reg: Registry(id, state, event),
  id: id,
  run: Run(state, event),
) -> Registry(id, state, event) {
  let stored = case dict.get(reg.entries, id) {
    Ok(Live(current, ..)) -> waggle.pid(current) == waggle.pid(run)
    _ -> False
  }
  case dict.get(reg.entries, id) {
    // Already stored when `wake` started it.
    _ if stored -> reg
    Ok(Restarting(waiting)) -> {
      attach_followers(reg, id, run, True)
      list.each(waiting, process.send(_, Ok(run)))
      set(reg, id, Live(run, process.monitor(waggle.pid(run))))
    }
    // A restart whose Down message hasn't arrived yet, or a first start.
    _ -> {
      attach_followers(reg, id, run, True)
      set(reg, id, Live(run, process.monitor(waggle.pid(run))))
    }
  }
}

fn went_down(
  reg: Registry(id, state, event),
  down: process.Down,
) -> Registry(id, state, event) {
  let pid = case down {
    process.ProcessDown(pid:, ..) -> Ok(pid)
    process.PortDown(..) -> Error(Nil)
  }
  let found =
    dict.to_list(reg.entries)
    |> list.find(fn(pair) {
      case pair.1 {
        Live(run, ..) -> Ok(waggle.pid(run)) == pid
        Restarting(..) -> False
      }
    })
  case found, down.reason {
    // Not the run we know for any id: an old one, already replaced, or a
    // subscriber that has gone.
    Error(Nil), _ -> drop_followers_of(reg, pid)
    // Stopped for idleness. The supervisor leaves it stopped.
    Ok(#(id, _)), process.Normal ->
      Registry(..reg, entries: dict.delete(reg.entries, id))
    // Crashed. The supervisor is starting it again, and will register it.
    Ok(#(id, _)), _ -> set(reg, id, Restarting([]))
  }
}

fn drop_followers_of(
  reg: Registry(id, state, event),
  pid: Result(Pid, Nil),
) -> Registry(id, state, event) {
  let followers =
    dict.fold(reg.followers, dict.new(), fn(kept, id, subjects) {
      case list.filter(subjects, fn(s) { process.subject_owner(s) != pid }) {
        [] -> kept
        left -> dict.insert(kept, id, left)
      }
    })
  Registry(..reg, followers:)
}

fn set(
  reg: Registry(id, state, event),
  id: id,
  entry: Entry(state, event),
) -> Registry(id, state, event) {
  Registry(..reg, entries: dict.insert(reg.entries, id, entry))
}
