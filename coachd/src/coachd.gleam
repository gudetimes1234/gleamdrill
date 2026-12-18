//// coachd, the coach daemon. The TUI spawns it and talks JSON lines over
//// stdin and stdout (protocol v1, docs/prd/coachd.md), served by
//// `waggle/serve`. `tune` and `transcript` are read-only subcommands over
//// its logs.

import coachd/daemon
import coachd/protocol
import coachd/transcript
import coachd/tune
import waggle
import waggle/serve

pub fn main() -> Nil {
  // stdin and stdout as UTF-8 lines, and OTP's crash and supervisor reports
  // on stderr, before anything could log.
  serve.setup()
  case plain_arguments() {
    ["tune", ..args] ->
      tune.run(args, daemon.config_from_env().runs_dir) |> print
    ["transcript", ..args] ->
      transcript.run(args, daemon.config_from_env().coach_dir) |> print
    _ -> run()
  }
}

/// A subcommand's text on stdout, or why not on stderr.
fn print(outcome: Result(String, String)) -> Nil {
  case outcome {
    Ok(text) -> {
      serve.write_line(text)
      serve.halt(0)
    }
    Error(why) -> {
      daemon.log(why)
      serve.halt(2)
    }
  }
}

/// The daemon: protocol v1 over stdin and stdout. The end of stdin means
/// the same as `quit`.
fn run() -> Nil {
  case daemon.start(daemon.config_from_env(), serve.write_line) {
    Error(why) -> {
      daemon.log("couldn't start the hive: " <> waggle.describe_error(why))
      serve.halt(1)
    }
    Ok(d) ->
      serve.new(d, fn(d, line) {
        case daemon.handle_line(d, line) {
          #(d, True) -> #(d, serve.Continue)
          #(d, False) -> #(d, serve.Stop)
        }
      })
      |> serve.ready(protocol.ready(daemon.capabilities(d)))
      |> serve.on_ready(daemon.replay_pending)
      |> serve.on_stop(fn(d, ending) {
        // `quit` shut the daemon down already.
        case ending {
          serve.EndOfInput -> daemon.shutdown(d)
          serve.Stopped -> Nil
        }
        0
      })
      |> serve.run
  }
}

/// `entrypoint.sh run`'s arguments.
@external(erlang, "coachd_ffi", "plain_arguments")
fn plain_arguments() -> List(String)
