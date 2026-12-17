//// The judge (M3): Sonnet, asked once per `offer_followup`, whether to grow
//// the problem and how to word it. It only picks among follow-ups the TUI
//// already found eligible and words the ask; tests decide pass or fail.
////
//// It runs as a child process in a fresh temporary folder, its turn read
//// from a file there (never the daemon's stdin), and is killed if it takes
//// longer than the limit. Its reply is used only if `parse` and `check`
//// accept it; otherwise the daemon gives the default answer.

import coachd/followup.{type Request}
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import waggle

pub type Judge {
  /// `GLEAMDRILL_JUDGE=0|off|false`: always the default answer.
  Off
  /// `claude -p --model sonnet …`.
  Claude
  /// `GLEAMDRILL_JUDGE_CMD`, run with `/bin/sh -c`.
  Shell(command: String)
}

/// The judge to use, from `GLEAMDRILL_JUDGE` and `GLEAMDRILL_JUDGE_CMD`.
pub fn from_env(
  flag: Result(String, Nil),
  command: Result(String, Nil),
) -> Judge {
  case flag {
    Ok("0") | Ok("off") | Ok("false") -> Off
    _ ->
      case command {
        Ok(cmd) if cmd != "" -> Shell(cmd)
        _ -> Claude
      }
  }
}

/// The time limit in ms, from `GLEAMDRILL_JUDGE_TIMEOUT_MS` (tests shorten it).
pub fn timeout_from_env(value: Result(String, Nil)) -> Int {
  case result.try(value, int.parse) {
    Ok(ms) if ms > 0 -> ms
    _ -> followup.judge_limit_ms
  }
}

/// What the judge said, once it passed `check`.
pub type Verdict {
  Verdict(
    pick: Option(String),
    approach: String,
    already_optimal: Bool,
    ask: Option(String),
    note: String,
  )
}

// ---------------------------------------------------------------- the prompt

pub fn system_prompt() -> String {
  "You are an interview coach deciding whether to grow a coding problem the way an interviewer would, now that the learner's code passes its tests.

Do this:
1. Read the learner's code and work out its approach and its time and space complexity.
2. Compare it with the reference variants. If the code is already optimal, do not pick a follow-up of kind \"faster\". If it is already recursive, do not pick \"recursion\"; if it is already tail-recursive, do not pick \"tail-recursion\". If it already uses no extra space, do not pick \"no-extra-space\".
3. Read the memory page. If it shows recent struggles with this concept (low ratings, many runs, failed follow-ups, asked hints), prefer basic review: pick null.
4. Pick at most one of the eligible follow-up ids, or null. Never invent an id.
5. If you pick one, reword its ask in an interviewer's voice: at most 2 sentences and 200 characters, a hard limit. You may state the target the follow-up asks for, such as \"in O(log n) time\", \"without extra space\" or \"recursively\": that is the requirement. Never name or hint at the technique that gets there: no \"binary search\", \"two pointers\", \"halve\", \"use the sorted structure\" or \"use the array's structure\".
   Good: \"That works. Can you find the minimum in O(log n) time?\"
   Bad: \"Your scan visits every element. Can you use the array's structure to find the minimum in logarithmic time?\" (it hints at the method)
6. Write one line for the learner's memory page: what you noticed about their approach.

Reply with ONLY this JSON object, no prose and no code fence:
{\"pick\": \"<eligible id>\" or null, \"approach\": \"<their approach and complexity, short>\", \"already_optimal\": true or false, \"ask\": \"<the reworded ask, or empty>\", \"note\": \"<one line for the learner's memory>\"}"
}

/// The turn: everything the judge sees about this question.
pub fn turn(request: Request, memory_page: String) -> String {
  let code =
    string.split(request.code, "\n")
    |> list.index_map(fn(line, i) {
      string.pad_start(int.to_string(i + 1), 4, " ") <> " | " <> line
    })
    |> string.join("\n")
  let variants = case request.variants {
    [] -> "(none given)"
    vs ->
      list.map(vs, fn(v) { "- " <> v.label <> ": " <> v.complexity })
      |> string.join("\n")
  }
  let eligible =
    list.map(request.eligible, fn(e) {
      "- id "
      <> json.to_string(json.string(e.id))
      <> case e.kind {
        "" -> ""
        kind -> ", kind " <> kind
      }
      <> case e.ask {
        "" -> ""
        ask -> ", authored ask: " <> ask
      }
    })
    |> string.join("\n")
  let memory = case string.trim(memory_page) {
    "" -> "(no memory page yet)"
    page -> page
  }
  "Problem step: "
  <> request.stem
  <> "\nConcept: "
  <> request.concept
  <> "\nUnderstanding score: "
  <> int.to_string(float.round(request.score *. 100.0))
  <> "%. Help level: "
  <> int.to_string(request.help)
  <> " (0 = no help, 10 = full help).\n\nThe learner's code (it passes the base tests):\n"
  <> code
  <> "\n\nReference variants and their complexity:\n"
  <> variants
  <> "\n\nEligible follow-ups (pick at most one id, or null):\n"
  <> eligible
  <> "\n\nThe learner's memory page for this concept:\n<<<\n"
  <> memory
  <> "\n>>>\n\nReply with only the JSON object."
}

// ---------------------------------------------------------------- running it

/// The program and arguments that read the turn from `turn.txt` in the
/// working folder.
pub fn command_line(judge: Judge) -> #(String, List(String)) {
  case judge {
    Shell(cmd) -> #("/bin/sh", ["-c", "exec 0<turn.txt\n" <> cmd])
    Claude | Off -> #("/bin/sh", [
      "-c",
      "exec 0<turn.txt\nexec \"$@\"",
      "sh",
      "claude",
      ..claude_args()
    ])
  }
}

pub fn claude_args() -> List(String) {
  [
    "-p",
    "--model",
    "sonnet",
    "--effort",
    "low",
    "--output-format",
    "json",
    "--tools",
    "",
    "--strict-mcp-config",
    "--setting-sources",
    "",
    "--no-session-persistence",
    "--disable-slash-commands",
    "--system-prompt",
    system_prompt(),
  ]
}

/// A fresh folder for one judge under `tmp`.
pub fn folder(tmp: String) -> String {
  tmp <> "/coachd-judge-" <> int.to_string(unique())
}

/// Ask the judge in `dir` (made here, removed after). The folder holds
/// `turn.txt` (the judge's stdin) and `system.txt` (the system prompt, for a
/// `GLEAMDRILL_JUDGE_CMD` that wants it). `Error` says why its answer can't
/// be used.
///
/// No time limit here: it runs as `waggle.background_with` work, whose
/// timeout kills it. So it defers its cleanups with `waggle.defer_cleanup`:
/// if the work is killed (timed out, cancelled on quit), the child and every
/// process under it are killed and the folder is removed.
pub fn ask(
  judge: Judge,
  request: Request,
  memory_page: String,
  dir: String,
) -> Result(Verdict, String) {
  case judge {
    Off -> Error("the judge is off")
    _ -> {
      waggle.defer_cleanup(fn() { remove(dir) })
      let outcome = {
        use _ <- result.try(
          simplifile.create_directory_all(dir)
          |> result.map_error(simplifile.describe_error),
        )
        use _ <- result.try(
          simplifile.write(dir <> "/turn.txt", turn(request, memory_page))
          |> result.map_error(simplifile.describe_error),
        )
        use _ <- result.try(
          simplifile.write(dir <> "/system.txt", system_prompt())
          |> result.map_error(simplifile.describe_error),
        )
        let #(program, args) = command_line(judge)
        use #(child, os_pid) <- result.try(start_command(program, args, dir))
        waggle.defer_cleanup(fn() {
          kill_tree(os_pid)
          remove(dir)
        })
        let #(status, stdout) = wait_command(child)
        log("judge's raw reply: " <> clip(stdout, 4000))
        case status {
          0 -> parse(stdout) |> result.try(check(request, _))
          _ -> Error("exited with status " <> int.to_string(status))
        }
      }
      remove(dir)
      outcome
    }
  }
}

fn remove(dir: String) -> Nil {
  let _ = simplifile.delete(dir)
  Nil
}

// ---------------------------------------------------------------- the reply

/// Read the judge's stdout: `claude --output-format json`'s envelope with
/// the answer in `result`, or the answer object itself (a fake judge). The
/// answer may sit in a code fence or among other text: the outermost
/// `{…}` is read.
pub fn parse(stdout: String) -> Result(Verdict, String) {
  use text <- result.try(case json.parse(stdout, envelope_decoder()) {
    Ok(#(True, _)) -> Error("claude reported an error")
    Ok(#(False, text)) -> Ok(text)
    Error(_) -> Ok(stdout)
  })
  use object <- result.try(outermost_object(text))
  json.parse(object, verdict_decoder())
  |> result.map_error(fn(_) { "not the answer object: " <> clip(text, 200) })
}

fn envelope_decoder() -> Decoder(#(Bool, String)) {
  use result <- decode.field("result", decode.string)
  use is_error <- decode.optional_field("is_error", False, decode.bool)
  decode.success(#(is_error, result))
}

fn outermost_object(text: String) -> Result(String, String) {
  case string.split_once(text, "{") {
    Error(Nil) -> Error("no JSON object in: " <> clip(text, 200))
    Ok(#(_, after_open)) -> {
      let parts = string.split(after_open, "}")
      case list.length(parts) {
        n if n < 2 -> Error("no JSON object in: " <> clip(text, 200))
        n -> Ok("{" <> string.join(list.take(parts, n - 1), "}") <> "}")
      }
    }
  }
}

fn verdict_decoder() -> Decoder(Verdict) {
  use pick <- decode.field("pick", decode.optional(decode.string))
  use approach <- decode.optional_field("approach", "", decode.string)
  use already_optimal <- decode.optional_field(
    "already_optimal",
    False,
    decode.bool,
  )
  use ask <- decode.optional_field("ask", None, decode.optional(decode.string))
  use note <- decode.optional_field("note", "", decode.string)
  let ask = case pick, option.map(ask, string.trim) {
    // An ask means nothing without a pick; an empty one is no ask.
    None, _ | _, Some("") | _, None -> None
    Some(_), Some(text) -> Some(text)
  }
  decode.success(Verdict(
    pick: option.map(pick, string.trim),
    approach: string.trim(approach),
    already_optimal:,
    ask:,
    note: string.trim(note),
  ))
}

/// The pick is null or eligible, and the ask fits.
pub fn check(request: Request, verdict: Verdict) -> Result(Verdict, String) {
  case followup.accept(request, verdict.pick, verdict.ask) {
    True -> Ok(verdict)
    False ->
      Error(
        "rejected: pick "
        <> option.unwrap(verdict.pick, "null")
        <> " of "
        <> string.join(followup.ids(request), ", ")
        <> ", ask of "
        <> int.to_string(string.length(option.unwrap(verdict.ask, "")))
        <> " characters",
      )
  }
}

/// The judge's answer as the protocol's `followup` reply.
pub fn reply(request: Request, verdict: Verdict) -> followup.Reply {
  followup.Reply(
    req: request.req,
    pick: verdict.pick,
    ask: verdict.ask,
    source: followup.Judge,
  )
}

// ---------------------------------------------------------------- events

/// The event an accepted answer lands as: `judge_said`, with the stem, the
/// approach and the note (each cut to 200 characters) for the memory page,
/// and the offer's `req`, `pick` and `ask`, from which the `followup` reply
/// is written. Its id is `judge-<req>-<unix ms>`: the time keeps it unique
/// when a later TUI session reuses a req id.
pub fn said_event(request: Request, verdict: Verdict, at: Int) -> String {
  event_json(request, at, "judge_said", [
    #("approach", json.string(clip(verdict.approach, 200))),
    #("note", json.string(clip(verdict.note, 200))),
    #("pick", json.nullable(verdict.pick, json.string)),
    #("ask", json.nullable(verdict.ask, json.string)),
  ])
}

/// The event a judge that failed (no answer in time, a crash, an answer
/// `check` refused) lands as: `judge_failed`, with the default pick and why.
/// `apply` ignores it; the `followup` reply (`source: "default"`) is written
/// from it.
pub fn failed_event(request: Request, why: String, at: Int) -> String {
  event_json(request, at, "judge_failed", [
    #("pick", json.nullable(followup.default(request).pick, json.string)),
    #("why", json.string(clip(why, 200))),
  ])
}

fn event_json(
  request: Request,
  at: Int,
  kind: String,
  fields: List(#(String, json.Json)),
) -> String {
  json.object([
    #(
      "id",
      json.string(
        "judge-" <> option.unwrap(request.req, "") <> "-" <> int.to_string(at),
      ),
    ),
    #("concept", json.string(request.concept)),
    #("session", json.string("coachd")),
    #("at", json.int(at)),
    #("type", json.string(kind)),
    #("stem", json.string(request.stem)),
    #("req", json.nullable(request.req, json.string)),
    ..fields
  ])
  |> json.to_string
}

/// The `followup` reply a judge event in the log stands for, with the
/// event's id: `Error` for any other event, and for `judge_said` events
/// written before replies came from the log (they have no `pick`).
pub fn reply_of(event: String) -> Result(#(String, followup.Reply), Nil) {
  let decoder = {
    use id <- decode.field("id", decode.string)
    use kind <- decode.field("type", decode.string)
    use req <- decode.optional_field(
      "req",
      None,
      decode.optional(decode.string),
    )
    use pick <- decode.field("pick", decode.optional(decode.string))
    use ask <- decode.optional_field(
      "ask",
      None,
      decode.optional(decode.string),
    )
    case kind {
      "judge_said" ->
        decode.success(#(
          id,
          followup.Reply(req:, pick:, ask:, source: followup.Judge),
        ))
      "judge_failed" ->
        decode.success(#(
          id,
          followup.Reply(req:, pick:, ask: None, source: followup.Default),
        ))
      _ ->
        decode.failure(
          #(id, followup.Reply(req:, pick:, ask:, source: followup.Default)),
          "a judge event",
        )
    }
  }
  json.parse(event, decoder) |> result.replace_error(Nil)
}

/// Cut `text` to at most `n` characters.
pub fn clip(text: String, n: Int) -> String {
  case string.length(text) > n {
    True -> string.slice(text, 0, n - 1) <> "…"
    False -> text
  }
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int

@external(erlang, "coachd_ffi", "log")
fn log(text: String) -> Nil

/// A running command: an Erlang port.
type Child

/// Start `program` in `cwd`; the port and the OS process id.
@external(erlang, "coachd_ffi", "start_command")
fn start_command(
  program: String,
  args: List(String),
  cwd: String,
) -> Result(#(Child, Int), String)

/// Its stdout until it exits, and its exit status.
@external(erlang, "coachd_ffi", "wait_command")
fn wait_command(child: Child) -> #(Int, String)

/// Kill an OS process and every process under it.
@external(erlang, "coachd_ffi", "kill_tree")
pub fn kill_tree(os_pid: Int) -> Nil
