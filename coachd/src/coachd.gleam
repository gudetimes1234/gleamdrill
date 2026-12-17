//// coachd, the coach daemon. The TUI spawns it and talks JSON lines over
//// stdin and stdout (protocol v1, docs/prd/coachd.md). `tune` and
//// `transcript` are read-only subcommands over its logs.
////
//// stdin is read by a process of its own that hands each line to the main
//// loop, so a slow read never holds up the hive, and the hive never waits
//// on stdin.

import coachd/daemon
import coachd/protocol
import coachd/transcript
import coachd/tune
import gleam/erlang/process.{type Subject}
import gleam/string
import waggle

type Input {
  Line(String)
  Eof
}

pub fn main() -> Nil {
  setup_io()
  // Crash and supervisor reports would go to stdout and break the protocol.
  waggle.log_to_stderr()
  case plain_arguments() {
    ["tune", ..args] ->
      case tune.run(args, daemon.config_from_env().runs_dir) {
        Ok(text) -> {
          put_line(text)
          halt(0)
        }
        Error(why) -> {
          daemon.log(why)
          halt(2)
        }
      }
    ["transcript", ..args] ->
      case transcript.run(args, daemon.config_from_env().coach_dir) {
        Ok(text) -> {
          put_line(text)
          halt(0)
        }
        Error(why) -> {
          daemon.log(why)
          halt(2)
        }
      }
    _ -> serve()
  }
}

/// The daemon: protocol v1 over stdin and stdout.
fn serve() -> Nil {
  let config = daemon.config_from_env()
  let inputs = process.new_subject()
  case daemon.start(config, put_line) {
    Error(why) -> {
      daemon.log("couldn't start the hive: " <> string.inspect(why))
      halt(1)
    }
    Ok(d) -> {
      put_line(protocol.ready(daemon.capabilities(d)))
      let d = daemon.replay_pending(d)
      process.spawn(fn() { read_lines(inputs) })
      loop(d, inputs)
    }
  }
}

fn loop(d: daemon.Daemon, inputs: Subject(Input)) -> Nil {
  case process.receive_forever(inputs) {
    Line(line) ->
      case daemon.handle_line(d, line) {
        #(d, True) -> loop(d, inputs)
        #(_, False) -> halt(0)
      }
    // EOF on stdin means the same as quit.
    Eof -> {
      daemon.shutdown(d)
      halt(0)
    }
  }
}

fn read_lines(inputs: Subject(Input)) -> Nil {
  case get_line() {
    Ok(line) -> {
      process.send(inputs, Line(line))
      read_lines(inputs)
    }
    Error(Nil) -> process.send(inputs, Eof)
  }
}

@external(erlang, "coachd_ffi", "setup_io")
fn setup_io() -> Nil

/// `entrypoint.sh run`'s arguments.
@external(erlang, "coachd_ffi", "plain_arguments")
fn plain_arguments() -> List(String)

@external(erlang, "coachd_ffi", "get_line")
fn get_line() -> Result(String, Nil)

@external(erlang, "coachd_ffi", "put_line")
fn put_line(line: String) -> Nil

@external(erlang, "coachd_ffi", "halt")
fn halt(status: Int) -> Nil
