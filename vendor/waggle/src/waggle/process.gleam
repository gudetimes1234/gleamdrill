//// A program outside the BEAM that keeps running and talks in lines: a model
//// CLI kept open across the turns of a chat, a language server, a REPL.
//// For a program that runs once and exits, use `waggle/command`.
////
//// ```gleam
//// import gleam/erlang/process
//// import waggle/process as child
////
//// let assert Ok(cat) = child.new("cat", []) |> child.start
//// child.send_line(cat, "hello")
//// child.receive(cat, 1000)
//// // -> Ok(child.Line("hello"))
//// child.stop(cat)
//// ```
////
//// - The process that calls `start` owns the program: only it gets its
////   messages, a `Line` for each line of stdout and `Exited` when it exits.
////   Read them with `receive`, or with `select` in a `process.Selector` next
////   to the other things the owner waits for.
//// - `send_line` writes a line to its stdin, from any process.
//// - `stop` kills the program, every process under it, and every process
////   left in its process group. The same happens when the owner ends for
////   any reason, and, when the owner is `background_with` or `start_worker`
////   work, when that work is stopped, times out or crashes: `start`
////   registers the kill with `waggle.defer_cleanup`.
//// - Arguments are a list, passed to the program as they are. No shell ever
////   reads them.
////
//// Linux and macOS.

import gleam/erlang/process as beam
import gleam/result
import waggle

/// A program to start, with its arguments and settings. Start from `new`.
pub opaque type Program {
  Program(
    program: String,
    args: List(String),
    cwd: String,
    env: List(#(String, String)),
    stderr: Stderr,
  )
}

/// Where the program's stderr goes.
pub type Stderr {
  /// Where this program's own stderr goes (the default).
  Inherit
  /// Into stdout: its lines arrive as `Line` messages too.
  ToStdout
  /// Appended to the file at this path (relative to `cwd`).
  ToFile(path: String)
  /// Nowhere.
  Discard
}

/// A running program. The process that started it gets its messages.
pub opaque type Child {
  Child(handle: Handle, messages: beam.Subject(Message), os_pid: Int)
}

/// What the owner of a program receives from it.
pub type Message {
  /// One whole line of its stdout, without the line ending (`\n` or
  /// `\r\n`), however long. Bytes that aren't valid UTF-8 come out as
  /// U+FFFD. A last line with no newline after it comes when it exits.
  Line(String)
  /// It exited with this status, the last message it sends. A program
  /// killed by a signal exits with 128 + the signal's number.
  Exited(status: Int)
}

/// Why a program didn't start.
pub type StartError {
  /// No such program on `PATH`, or no file at that path.
  NotFound(program: String)
  /// The `cwd` given is not a directory.
  NoSuchDirectory(path: String)
  /// The OS refused to start it.
  CannotStart(reason: String)
}

/// `program` with `args`, run in the current directory, with this
/// program's environment and stderr. A name without a `/` is looked up on
/// `PATH`; a path with one is taken relative to `cwd`.
pub fn new(program: String, args: List(String)) -> Program {
  Program(program:, args:, cwd: ".", env: [], stderr: Inherit)
}

/// Run it in `dir`.
pub fn cwd(program: Program, dir: String) -> Program {
  Program(..program, cwd: dir)
}

/// Set the environment variable `name` to `value` for it, on top of this
/// program's own environment.
pub fn env(program: Program, name: String, value: String) -> Program {
  Program(..program, env: [#(name, value), ..program.env])
}

/// Where its stderr goes. `Inherit` by default.
pub fn stderr(program: Program, stderr: Stderr) -> Program {
  Program(..program, stderr:)
}

/// Start the program. The calling process becomes its owner and gets its
/// messages.
///
/// The program, the processes under it and its process group are killed
/// when `stop` is called, when the owner ends, and, inside work, when the
/// work is stopped, times out or crashes. Each program an Erlang port
/// starts leads a process group of its own, so a child it leaves behind
/// (one whose parent exited when its stdin closed, say) is still found. A
/// process that starts a session of its own (a daemon) is not.
pub fn start(program: Program) -> Result(Child, StartError) {
  use cwd <- result.try(
    check_dir(program.cwd)
    |> result.replace_error(NoSuchDirectory(program.cwd)),
  )
  use exe <- result.try(
    find_program(program.program, cwd)
    |> result.replace_error(NotFound(program.program)),
  )
  let messages = beam.new_subject()
  use handle <- result.map(
    start_port(exe, program.args, cwd, program.env, program.stderr, beam.send(
      messages,
      _,
    ))
    |> result.map_error(CannotStart),
  )
  let child = Child(handle:, messages:, os_pid: handle_os_pid(handle))
  waggle.defer_cleanup(fn() { stop(child) })
  child
}

/// Write `line` and a newline to the program's stdin. `False` once it has
/// exited or been stopped. Any process can call it.
pub fn send_line(child: Child, line: String) -> Bool {
  ffi_send_line(child.handle, line)
}

/// The next message from the program, waiting up to `timeout` ms. Only its
/// owner gets them.
pub fn receive(child: Child, timeout: Int) -> Result(Message, Nil) {
  beam.receive(child.messages, timeout)
}

/// Add the program's messages to a selector, mapped with `mapping`. Only
/// its owner gets them.
///
/// ```gleam
/// let selector =
///   process.new_selector()
///   |> process.select_map(turns, Turn)
///   |> child.select(cli, Heard)
/// ```
pub fn select(
  selector: beam.Selector(a),
  child: Child,
  mapping: fn(Message) -> a,
) -> beam.Selector(a) {
  beam.select_map(selector, child.messages, mapping)
}

/// Kill the program, every process under it and its process group, and
/// wait until they are killed. Safe to call more than once, from any
/// process, and after the program has exited (its group may still hold
/// children it left).
pub fn stop(child: Child) -> Nil {
  ffi_stop(child.handle)
}

/// The program's OS process id. It is also the id of its process group.
pub fn os_pid(child: Child) -> Int {
  child.os_pid
}

/// One line saying what went wrong, for a log.
pub fn describe_error(error: StartError) -> String {
  case error {
    NotFound(program) -> "program not found: " <> program
    NoSuchDirectory(path) -> "not a directory: " <> path
    CannotStart(reason) -> "couldn't start: " <> reason
  }
}

// ---------------------------------------------------------------- ffi

type Handle

@external(erlang, "waggle_command_ffi", "check_dir")
fn check_dir(dir: String) -> Result(String, Nil)

@external(erlang, "waggle_command_ffi", "find_program")
fn find_program(program: String, cwd: String) -> Result(String, Nil)

@external(erlang, "waggle_process_ffi", "start")
fn start_port(
  exe: String,
  args: List(String),
  cwd: String,
  env: List(#(String, String)),
  stderr: Stderr,
  deliver: fn(Message) -> Nil,
) -> Result(Handle, String)

@external(erlang, "waggle_process_ffi", "os_pid")
fn handle_os_pid(handle: Handle) -> Int

@external(erlang, "waggle_process_ffi", "send_line")
fn ffi_send_line(handle: Handle, line: String) -> Bool

@external(erlang, "waggle_process_ffi", "stop")
fn ffi_stop(handle: Handle) -> Nil
