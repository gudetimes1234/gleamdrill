//// A long-running program that talks in lines over stdin and stdout, such
//// as a daemon another program spawns and drives with JSON lines.
////
//// ```gleam
//// import gleam/int
//// import waggle/serve
////
//// pub fn main() {
////   serve.new(0, fn(count, line) {
////     case line {
////       "quit" -> #(count, serve.Stop)
////       _ -> {
////         serve.write_line("got " <> line)
////         #(count + 1, serve.Continue)
////       }
////     }
////   })
////   |> serve.ready("{\"type\":\"ready\"}")
////   |> serve.on_stop(fn(count, _ending) {
////     serve.log("handled " <> int.to_string(count) <> " lines")
////     0
////   })
////   |> serve.run
//// }
//// ```
////
//// `run` takes care of the parts every such program gets wrong once:
////
//// - stdin and stdout carry UTF-8 text.
//// - OTP's logger, crash reports and supervisor reports go to stderr. A
////   program started with `-noshell` (`gleam run`, an Erlang shipment)
////   prints them on stdout otherwise, in the middle of the protocol.
//// - A process of its own reads stdin, so the handler never waits on input
////   and input never waits on the handler.
//// - The end of stdin (the other program closed the pipe or quit) stops the
////   server the same way `Stop` does, so `on_stop` can flush first.
//// - Once stopped, the VM halts with the code `on_stop` returns.
////
//// Parsing is up to the handler: lines in, lines out. Each line arrives
//// without its line ending (`\n` or `\r\n`).

/// What the handler wants after a line.
pub type Next {
  /// Keep reading lines.
  Continue
  /// Stop: call `on_stop`, then halt.
  Stop
}

/// Why the server stopped.
pub type Ending {
  /// The handler returned `Stop`.
  Stopped
  /// stdin ended.
  EndOfInput
}

/// A line server. Start from `new`, finish with `run`.
pub opaque type Server(state) {
  Server(
    state: state,
    handle: fn(state, String) -> #(state, Next),
    ready: Result(String, Nil),
    on_ready: fn(state) -> state,
    on_stop: fn(state, Ending) -> Int,
  )
}

/// A server that starts with `state` and gives each line of stdin to
/// `handle`, in order, one at a time. `handle` writes its replies with
/// `write_line`. By default there is no ready line and it halts with 0.
pub fn new(
  state: state,
  handle: fn(state, String) -> #(state, Next),
) -> Server(state) {
  Server(
    state:,
    handle:,
    ready: Error(Nil),
    on_ready: fn(state) { state },
    on_stop: fn(_, _) { 0 },
  )
}

/// Write `line` on stdout before any input is handled, so the other program
/// knows the server is up.
pub fn ready(server: Server(state), line: String) -> Server(state) {
  Server(..server, ready: Ok(line))
}

/// Call `f` once, after the ready line is written and before the first line
/// of input is handled. Lines it writes come after the ready line: replay
/// work left from a previous run here.
pub fn on_ready(server: Server(state), f: fn(state) -> state) -> Server(state) {
  Server(..server, on_ready: f)
}

/// Call `f` when the server stops, from `Stop` or the end of stdin: flush,
/// stop a hive, write a last line. The VM then halts with the code `f`
/// returns.
pub fn on_stop(
  server: Server(state),
  f: fn(state, Ending) -> Int,
) -> Server(state) {
  Server(..server, on_stop: f)
}

/// Serve until `Stop` or the end of stdin, then halt the VM. Never returns.
///
/// If `handle`, `on_ready` or `on_stop` crashes, the crash is written to
/// stderr and the VM halts with 70 (`EX_SOFTWARE`), so a crash never leaves
/// the other program waiting on a server that no longer reads.
pub fn run(server: Server(state)) -> Nil {
  setup()
  let code = case
    rescue(fn() {
      case server.ready {
        Ok(line) -> write_line(line)
        Error(Nil) -> Nil
      }
      let state = server.on_ready(server.state)
      let inputs = start_reader()
      loop(server, state, inputs)
    })
  {
    Ok(code) -> code
    Error(crash) -> {
      log("serve: crashed: " <> crash)
      70
    }
  }
  halt(code)
}

fn loop(server: Server(state), state: state, inputs: Reader) -> Int {
  case next_input(inputs) {
    Ok(line) ->
      case server.handle(state, line) {
        #(state, Continue) -> loop(server, state, inputs)
        #(state, Stop) -> server.on_stop(state, Stopped)
      }
    Error(Nil) -> server.on_stop(state, EndOfInput)
  }
}

/// Write `line` and a newline on stdout. Safe to call from any process:
/// each line is written whole, never interleaved with another.
@external(erlang, "waggle_serve_ffi", "put_line")
pub fn write_line(line: String) -> Nil

/// Write `text` and a newline on stderr, the place for a server's own log.
@external(erlang, "waggle_serve_ffi", "log")
pub fn log(text: String) -> Nil

/// Set up stdin and stdout for UTF-8 lines and move OTP's logger, with its
/// crash and supervisor reports, to stderr. `run` does this first; call it
/// yourself if the program does work that could log before `run`, such as
/// starting a hive. Calling it twice is harmless.
@external(erlang, "waggle_serve_ffi", "setup")
pub fn setup() -> Nil

/// Halt the VM with `code`, after what was written to stdout and stderr is
/// out. For a program that has to give up before `run`, such as when its
/// hive can't start.
@external(erlang, "waggle_serve_ffi", "halt")
pub fn halt(code: Int) -> Nil

// ---------------------------------------------------------------- ffi

type Reader

@external(erlang, "waggle_serve_ffi", "start_reader")
fn start_reader() -> Reader

@external(erlang, "waggle_serve_ffi", "next_input")
fn next_input(reader: Reader) -> Result(String, Nil)

@external(erlang, "waggle_serve_ffi", "rescue")
fn rescue(f: fn() -> a) -> Result(a, String)
