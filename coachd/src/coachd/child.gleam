//// A long-lived OS child process, spoken to in lines: start it, write a line
//// to its stdin, get its stdout lines and its exit as messages, kill it and
//// everything under it. The coach (`coachd/coach`) runs `claude` this way.
////
//// Kept small and apart on purpose: waggle 0.3 is to grow a
//// `waggle/process` module from exactly this, and coachd will move to it.
////
//// The child belongs to the process that started it: only that process
//// gets its messages (`select`), and the child's pipes close if it dies.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/process.{type Selector}

pub type Child

/// What the child said or did, as the owner receives it.
pub type Message {
  /// One whole line of its stdout, without the line ending.
  Line(String)
  /// It exited with this status.
  Exited(status: Int)
  /// Not about the child, or part of a line whose end hasn't come yet.
  Unrelated
}

/// Start `program` (a name on PATH or a path) with `args` in `cwd`.
@external(erlang, "coachd_child_ffi", "start")
pub fn start(
  program: String,
  args: List(String),
  cwd: String,
) -> Result(Child, String)

/// Its OS process id.
@external(erlang, "coachd_child_ffi", "os_pid")
pub fn os_pid(child: Child) -> Int

/// Write `line` and a newline to its stdin. False when it is gone.
@external(erlang, "coachd_child_ffi", "send_line")
pub fn send_line(child: Child, line: String) -> Bool

/// Kill it and every process under it.
@external(erlang, "coachd_child_ffi", "kill_tree")
pub fn kill_tree(child: Child) -> Nil

/// Add the child's messages to `selector`. It takes every message nothing
/// before it took, so add it last; what isn't the child's maps from
/// `Unrelated`.
pub fn select(
  selector: Selector(a),
  child: Child,
  mapping: fn(Message) -> a,
) -> Selector(a) {
  process.select_other(selector, fn(message) {
    mapping(classify(message, child))
  })
}

@external(erlang, "coachd_child_ffi", "classify")
fn classify(message: Dynamic, child: Child) -> Message
