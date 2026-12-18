//// Run a program outside the BEAM and collect what it printed.
////
//// ```gleam
//// import waggle/command
////
//// let assert Ok(out) =
////   command.new("claude", ["-p", "--output-format", "json"])
////   |> command.cwd(dir)
////   |> command.stdin(command.FromString(turn))
////   |> command.timeout(60_000)
////   |> command.run
//// out.exit_code  // 0
//// out.stdout     // what it printed
//// ```
////
//// - Arguments are a list, passed to the program as they are. No shell ever
////   reads them, so a quote, `;` or `$` in an argument is just a character.
//// - stdin is a string, a file or nothing, and the program sees the end of
////   it, so a CLI that reads stdin to the end (`claude -p`) never waits for
////   more.
//// - stdout and stderr are collected separately: a program's JSON on stdout
////   stays parseable however much it warns on stderr.
//// - On timeout, the program, every process under it and every process
////   left in its process group are killed.
//// - Inside `waggle.background_with` or `race_with` work, a command still
////   running when the work is cancelled or times out is killed with its
////   whole process tree and group. The same happens if the process that called `run`
////   dies for any other reason.
////
//// Linux and macOS. The program runs through `/bin/sh` only to point its
//// stdin and stderr at files before it starts (an Erlang port can't close a
//// child's stdin on its own), with every argument passed as a positional
//// parameter, never as shell text.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import waggle

/// A program to run, with its arguments and settings. Start from `new`.
pub opaque type Command {
  Command(
    program: String,
    args: List(String),
    cwd: String,
    stdin: Stdin,
    timeout: Option(Int),
  )
}

/// What the program reads on stdin. It always sees the end of its input.
pub type Stdin {
  /// These bytes, then the end.
  FromString(String)
  /// The file at this path (relative to the command's `cwd`).
  FromFile(String)
  /// Nothing: stdin is empty (`/dev/null`).
  Closed
}

/// How a program that ran to the end exited, and what it printed. A
/// non-zero exit code is not an error: the program ran. A program killed by
/// a signal exits with 128 + the signal's number. Bytes that aren't valid
/// UTF-8 come out as U+FFFD.
pub type Output {
  Output(exit_code: Int, stdout: String, stderr: String)
}

/// Why a command gave no `Output`.
pub type CommandError {
  /// No such program on `PATH`, or no file at that path.
  NotFound(program: String)
  /// The `cwd` given is not a directory.
  NoSuchDirectory(path: String)
  /// The `FromFile` path can't be opened for reading.
  CannotReadStdin(path: String)
  /// It was killed after `timeout` milliseconds, with every process it
  /// started. What it printed until then is kept.
  TimedOut(after: Int, stdout: String, stderr: String)
  /// The OS refused to start it, or its scratch folder couldn't be made.
  CannotStart(reason: String)
}

/// `program` with `args`, run in the current directory with stdin closed
/// and no timeout. A name without a `/` is looked up on `PATH`; a path with
/// one is taken relative to `cwd`.
pub fn new(program: String, args: List(String)) -> Command {
  Command(program:, args:, cwd: ".", stdin: Closed, timeout: None)
}

/// Run it in `dir`.
pub fn cwd(command: Command, dir: String) -> Command {
  Command(..command, cwd: dir)
}

/// What it reads on stdin. `Closed` by default.
pub fn stdin(command: Command, stdin: Stdin) -> Command {
  Command(..command, stdin:)
}

/// Kill it, with every process it started, after `ms` milliseconds.
///
/// Without a timeout `run` waits as long as the program takes, which is
/// right inside work that has a timeout of its own: the work's timeout
/// kills the command too.
pub fn timeout(command: Command, ms: Int) -> Command {
  Command(..command, timeout: Some(ms))
}

/// Run the command and wait until it exits or times out.
///
/// Called inside `waggle.background_with` or `race_with` work, it registers
/// a cleanup with `waggle.defer_cleanup`: if the work is cancelled, times
/// out or loses its race while the command runs, the command and every
/// process it started are killed before the work's cleanups finish.
///
/// The program's own children are killed with it on timeout or cancel. A
/// child that outlives a program which exited normally is left alone, and
/// one that keeps the program's stdout open makes `run` wait for it (as a
/// shell's `$(...)` would): give such commands a timeout.
pub fn run(command: Command) -> Result(Output, CommandError) {
  use cwd <- result.try(
    check_dir(command.cwd)
    |> result.replace_error(NoSuchDirectory(command.cwd)),
  )
  use exe <- result.try(
    find_program(command.program, cwd)
    |> result.replace_error(NotFound(command.program)),
  )
  use stdin <- result.try(case command.stdin {
    Closed -> Ok(NoInput)
    FromString(text) -> Ok(Text(text))
    FromFile(path) ->
      check_file(#(path, cwd))
      |> result.map(File)
      |> result.replace_error(CannotReadStdin(path))
  })
  use scratch <- result.try(
    make_temp_dir("waggle-command") |> result.map_error(CannotStart),
  )
  use handle <- result.try(
    start(exe, command.args, cwd, stdin, scratch)
    |> result.map_error(CannotStart),
  )
  waggle.defer_cleanup(fn() { abandon(handle) })
  let ms = option.unwrap(command.timeout, -1)
  case finish(handle, ms) {
    Exited(status, stdout, stderr) -> Ok(Output(status, stdout, stderr))
    TimedOutWith(stdout, stderr) -> Error(TimedOut(ms, stdout, stderr))
  }
}

/// One line saying what went wrong, for a log.
pub fn describe_error(error: CommandError) -> String {
  case error {
    NotFound(program) -> "program not found: " <> program
    NoSuchDirectory(path) -> "not a directory: " <> path
    CannotReadStdin(path) -> "can't read stdin file: " <> path
    TimedOut(after:, ..) -> "timed out after " <> int.to_string(after) <> " ms"
    CannotStart(reason) -> "couldn't start: " <> reason
  }
}

// ---------------------------------------------------------------- folders

/// A new, empty folder under the system's temp folder (`$TMPDIR`, else
/// `/tmp`), named so that no other call, VM or run gets the same one.
///
/// It is removed when the process that made it ends, for any reason, and
/// when the `background_with` or `race_with` work that made it is cancelled
/// or times out. Work runs in a process of its own, so a folder made inside
/// work lasts exactly as long as the work. In a long-lived process, use
/// `with_temp_dir` instead.
pub fn temp_dir() -> Result(String, CommandError) {
  use dir <- result.try(
    make_temp_dir("waggle") |> result.map_error(CannotStart),
  )
  let _guard = guard_dir(dir)
  waggle.defer_cleanup(fn() { remove_dir(dir) })
  Ok(dir)
}

/// Make a temp folder as `temp_dir` does, call `f` with it, and remove it
/// once `f` returns or crashes, or the work it runs in is cancelled.
///
/// ```gleam
/// use dir <- command.with_temp_dir()
/// let assert Ok(Nil) = simplifile.write(dir <> "/turn.txt", turn)
/// command.new("judge", ["turn.txt"]) |> command.cwd(dir) |> command.run
/// ```
pub fn with_temp_dir(f: fn(String) -> a) -> Result(a, CommandError) {
  use dir <- result.try(
    make_temp_dir("waggle") |> result.map_error(CannotStart),
  )
  let guard = guard_dir(dir)
  waggle.defer_cleanup(fn() { remove_dir(dir) })
  Ok(
    run_then(fn() { f(dir) }, fn() {
      remove_dir(dir)
      release(guard)
    }),
  )
}

/// Kill an OS process and every process under it: each is stopped first
/// (SIGSTOP), so it can't start another while its children are looked up,
/// then the whole tree is killed (SIGKILL). `run` does this on timeout and
/// cancel, then kills the program's process group too; this is for
/// processes started some other way.
@external(erlang, "waggle_command_ffi", "kill_tree")
pub fn kill_tree(os_pid: Int) -> Nil

// ---------------------------------------------------------------- ffi

type Handle

type Guard

type StdinSpec {
  NoInput
  Text(String)
  File(String)
}

type Finished {
  Exited(Int, String, String)
  TimedOutWith(String, String)
}

@external(erlang, "waggle_command_ffi", "check_dir")
fn check_dir(dir: String) -> Result(String, Nil)

@external(erlang, "waggle_command_ffi", "find_program")
fn find_program(program: String, cwd: String) -> Result(String, Nil)

@external(erlang, "waggle_command_ffi", "check_file")
fn check_file(path_in: #(String, String)) -> Result(String, Nil)

@external(erlang, "waggle_command_ffi", "make_temp_dir")
fn make_temp_dir(prefix: String) -> Result(String, String)

@external(erlang, "waggle_command_ffi", "start")
fn start(
  exe: String,
  args: List(String),
  cwd: String,
  stdin: StdinSpec,
  scratch: String,
) -> Result(Handle, String)

@external(erlang, "waggle_command_ffi", "finish")
fn finish(handle: Handle, timeout: Int) -> Finished

@external(erlang, "waggle_command_ffi", "abandon")
fn abandon(handle: Handle) -> Nil

@external(erlang, "waggle_command_ffi", "guard_dir")
fn guard_dir(dir: String) -> Guard

@external(erlang, "waggle_command_ffi", "release")
fn release(guard: Guard) -> Nil

@external(erlang, "waggle_command_ffi", "remove_dir")
fn remove_dir(dir: String) -> Nil

@external(erlang, "waggle_command_ffi", "run_then")
fn run_then(f: fn() -> a, after: fn() -> Nil) -> a
