//// Helpers for tests of code that runs processes: fresh folders, killing a
//// process and waiting until it is gone, polling until something holds,
//// a process that keeps killing another, and checks for leftover OS
//// processes. They work in any gleeunit test, with or without a hive.
////
//// ```gleam
//// import waggle/testing
////
//// pub fn survives_kills_test() {
////   let dir = testing.temp_dir("survives")
////   let bees = start_hive(dir)
////   let chaos =
////     testing.chaos(fn() { current_run_pid(bees) }, every: 20, max: 30)
////   // ... drive the hive ...
////   let kills = testing.stop_chaos(chaos)
////   assert kills > 0
////   assert testing.eventually(within: 2000, check: fn() { caught_up(bees) })
//// }
//// ```

import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/list
import gleam/string
import waggle/command

/// A new, empty folder for one test, under `build/test-tmp/` in the
/// current directory (the project's root under `gleam test`). Its name
/// starts with `name` and holds the VM's OS process id, the time and a
/// counter, so no other test, VM or run gets the same one. It is not
/// removed, so a failing test leaves it to look at.
pub fn temp_dir(name: String) -> String {
  let dir =
    cwd()
    <> "/build/test-tmp/"
    <> name
    <> "-"
    <> os_pid()
    <> "-"
    <> int.to_string(system_time_ms())
    <> "-"
    <> int.to_string(unique())
  let assert Ok(Nil) = make_fresh_dir(dir)
  dir
}

/// Kill `pid` and wait until it is gone. Panics if it hasn't gone within 5
/// seconds. A process that is already gone returns at once.
pub fn kill_and_wait(pid: Pid) -> Nil {
  let monitor = process.monitor(pid)
  process.kill(pid)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(5000)
  case down {
    Ok(_) -> Nil
    Error(Nil) -> panic as "kill_and_wait: the process didn't go down in 5 s"
  }
}

/// Call `check` every 10 ms until it returns `True` (then `True`) or
/// `within` milliseconds have passed (then `False`). It is always called at
/// least once. A `check` that crashes counts as `False`.
///
/// ```gleam
/// assert testing.eventually(within: 1000, check: fn() {
///   testing.os_processes_matching("sleep 31.5") == []
/// })
/// ```
pub fn eventually(within timeout: Int, check check: fn() -> Bool) -> Bool {
  poll(monotonic_ms() + timeout, check)
}

fn poll(deadline: Int, check: fn() -> Bool) -> Bool {
  case rescue(check) {
    Ok(True) -> True
    _ ->
      case monotonic_ms() >= deadline {
        True -> False
        False -> {
          process.sleep(10)
          poll(deadline, check)
        }
      }
  }
}

// ---------------------------------------------------------------- chaos

/// A process that keeps killing another. Stop it with `stop_chaos`.
pub opaque type Chaos {
  Chaos(stop: Subject(Subject(Int)), pid: Pid)
}

/// Start a process that, about every `every` milliseconds (at random
/// between half and one and a half times that), calls `target` and kills
/// the process it returns, until it has killed `max` times. `target`
/// returning `Error`, or crashing, skips that turn: the process it looks
/// for may be restarting.
///
/// The killer is linked to the caller, so a failing test stops it too.
///
/// ```gleam
/// let chaos =
///   testing.chaos(
///     fn() {
///       case hive.wake(bees, "run-1") {
///         Ok(run) -> Ok(waggle.pid(run))
///         Error(_) -> Error(Nil)
///       }
///     },
///     every: 20,
///     max: 30,
///   )
/// ```
pub fn chaos(
  target: fn() -> Result(Pid, Nil),
  every every: Int,
  max max: Int,
) -> Chaos {
  let started = process.new_subject()
  let pid =
    process.spawn(fn() {
      let stop = process.new_subject()
      process.send(started, stop)
      chaos_loop(target, every, max, stop, 0)
    })
  let assert Ok(stop) = process.receive(started, 5000)
  Chaos(stop:, pid:)
}

fn chaos_loop(
  target: fn() -> Result(Pid, Nil),
  every: Int,
  max: Int,
  stop: Subject(Subject(Int)),
  kills: Int,
) -> Nil {
  let wait = int.max(1, every / 2 + int.random(int.max(1, every)))
  case process.receive(stop, wait) {
    Ok(reply) -> process.send(reply, kills)
    Error(Nil) if kills >= max -> chaos_loop(target, every, max, stop, kills)
    Error(Nil) ->
      case rescue(target) {
        Ok(Ok(pid)) -> {
          process.kill(pid)
          chaos_loop(target, every, max, stop, kills + 1)
        }
        _ -> chaos_loop(target, every, max, stop, kills)
      }
  }
}

/// Stop the killer and return how many processes it killed.
pub fn stop_chaos(chaos: Chaos) -> Int {
  let reply = process.new_subject()
  process.send(chaos.stop, reply)
  let assert Ok(kills) = process.receive(reply, 5000)
  kills
}

// ---------------------------------------------------------------- OS processes

/// Whether the OS process with this id is running. A zombie (exited, not
/// yet reaped by its parent) counts as gone.
pub fn os_process_alive(os_pid: Int) -> Bool {
  case
    command.new("ps", ["-o", "stat=", "-p", int.to_string(os_pid)])
    |> command.timeout(5000)
    |> command.run
  {
    Ok(command.Output(exit_code: 0, stdout:, ..)) -> {
      let stat = string.trim(stdout)
      stat != "" && !string.starts_with(stat, "Z")
    }
    _ -> False
  }
}

/// The ids of running OS processes whose command line contains `pattern`
/// (plain text, not a regex), zombies left out. Use a pattern unique to the
/// test, such as an odd argument (`sleep 31.4159`), so other programs on
/// the machine don't match.
pub fn os_processes_matching(pattern: String) -> List(Int) {
  case
    command.new("ps", ["-A", "-o", "pid=", "-o", "stat=", "-o", "args="])
    |> command.timeout(5000)
    |> command.run
  {
    Ok(command.Output(exit_code: 0, stdout:, ..)) ->
      stdout
      |> string.split("\n")
      |> list.filter_map(fn(line) {
        let words = list.filter(string.split(line, " "), fn(w) { w != "" })
        case words {
          [pid, stat, ..args] ->
            case
              !string.starts_with(stat, "Z")
              && string.contains(string.join(args, " "), pattern)
            {
              True -> int.parse(pid)
              False -> Error(Nil)
            }
          _ -> Error(Nil)
        }
      })
    _ -> []
  }
}

// ---------------------------------------------------------------- ffi

@external(erlang, "waggle_testing_ffi", "cwd")
fn cwd() -> String

@external(erlang, "waggle_testing_ffi", "os_pid")
fn os_pid() -> String

@external(erlang, "waggle_testing_ffi", "system_time_ms")
fn system_time_ms() -> Int

@external(erlang, "waggle_testing_ffi", "monotonic_ms")
fn monotonic_ms() -> Int

@external(erlang, "waggle_testing_ffi", "unique")
fn unique() -> Int

@external(erlang, "waggle_testing_ffi", "make_fresh_dir")
fn make_fresh_dir(dir: String) -> Result(Nil, String)

@external(erlang, "waggle_testing_ffi", "rescue")
fn rescue(f: fn() -> a) -> Result(a, String)
