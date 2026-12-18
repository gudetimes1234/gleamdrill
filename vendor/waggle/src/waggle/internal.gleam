//// Plumbing between `waggle` and `waggle/hive`. Not part of the public API:
//// it can change in any release.

import gleam/erlang/process.{type Pid, type Subject}
import gleam/option.{type Option}

/// What `waggle/hive` gives a run it starts.
pub type Hooks(run, control, work, error) {
  Hooks(
    /// The run's id, as text (`waggle.id`).
    id: String,
    /// Stop after this long with no messages and no work in flight.
    idle_ms: Option(Int),
    /// Finds the run that replaced this one, starting it if needed.
    rewake: Option(fn() -> Result(run, error)),
    /// Called in the new run's process before it takes any message.
    on_start: fn(run, control) -> Nil,
    /// Called for every piece of work started on the run, with the pid of the
    /// process that watches it.
    on_work: fn(work, Pid) -> Nil,
  )
}

/// What `waggle/hive` can do to a run that no one else can.
pub type Control(snapshot, update, work) {
  Control(
    /// Ask for the state, replying to the subject.
    ask: fn(Subject(snapshot)) -> Nil,
    /// Attach a follower without waiting. The subject identifies it (a
    /// second attach with the same subject replaces the first) and its owner
    /// is watched; `send` delivers each update. With `announce`, the run
    /// sends it a `Current` first.
    attach: fn(Subject(update), fn(update) -> Nil, Bool) -> Nil,
    /// Count this work as the run's own, as if the run had started it: it
    /// keeps the run from stopping for idleness and `waggle.cancel` reaches
    /// it. For work started by an earlier run of the same id.
    adopt: fn(work) -> Nil,
  )
}
