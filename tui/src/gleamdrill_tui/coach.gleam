//// The coach: Claude (Haiku, through the `claude` CLI on the learner's own
//// login) watching the code of a drill and saying, now and then, the one
//// thing that is going wrong.
////
//// Here: the coach's state and the pure rules that drive it (when a turn is
//// due, what a turn says, how a reply is read, what the record sums up to),
//// and thin wrappers over `coach_ffi.mjs`, which keeps the process. The app
//// (`app.gleam`) calls them; the view draws the strip from `Coach`.
////
//// `GLEAMDRILL_COACH=0` turns the coach off. `GLEAMDRILL_COACH_CMD` runs
//// another command in place of `claude` (the tests use a fake that answers
//// with canned JSON); it is run through `sh -c`.
////
//// On a concept's step with the coach daemon up and able (protocol v1.3,
//// the `coach` capability), the process runs in the daemon instead, one per
//// question, so every turn and reply is in the daemon's log (`Remote`).
//// Everything else here is the same either way; a coach that errors in the
//// daemon runs here again for the rest of the question.

import etui/text as etext
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamdrill/content/problem.{type Problem}
import gleamdrill/model as web
import gleamdrill_tui/coachd
import gleamdrill_tui/sys

// --- the state ------------------------------------------------------------------

/// What the coach said: the reply, whether the code had moved on a lot by
/// the time it came, and when.
pub type Said {
  Said(reply: Reply, stale: Bool, at: Int)
}

pub type Reply {
  Reply(kind: Kind, line: Option(Int), text: String)
}

pub type Kind {
  Silent
  Hint
  /// A bug that will fail a case: "error" in the reply.
  Mistake
  /// On track, or passing: "ok".
  Fine
  /// What it said when the learner talked to it (`Talk`): kept with the
  /// rest so the strip can step back to it.
  Answer
}

/// Why a turn is sent.
pub type Reason {
  /// The code changed and then sat still.
  Idle
  /// A run's result came in.
  AfterRun
  /// The learner pressed the ask key.
  Asked
  /// Before the code: the learner restated the problem or asked a
  /// clarifying question, as they would an interviewer.
  Clarify(question: String)
  /// A concept session's question grew: the learner took follow-up `id`,
  /// which asks `ask`; its new cases are in the drill's harness now.
  FollowUp(id: String, ask: String)
  /// The learner talked to the coach (the talk box), any time on a drill:
  /// what they typed.
  Talk(text: String)
}

/// The concept a session is about, for the coach's turns: its title and
/// summary, where the drill is in the session, the record's summary of
/// the concept (how the earlier sessions went), and the daemon's memory page
/// for it as read when the question started (capped; "" when there is none).
/// A track's drill that counts towards a concept (`concept.of_drill`) is
/// briefed as step 0 of 0: it is no session's step.
pub type Brief {
  Brief(
    id: String,
    title: String,
    summary: String,
    step: Int,
    of: Int,
    record: String,
    memory: String,
  )
}

pub type Process {
  NotStarted
  Running(id: Int)
  /// It died, wouldn't start or stopped answering, at `at`.
  Failed(at: Int, reason: String)
  /// Off: `GLEAMDRILL_COACH=0`, or no `claude` to run.
  Off
}

pub type InFlight {
  InFlight(reason: Reason, sent_at: Int, code: String)
}

pub type Coach {
  Coach(
    process: Process,
    /// A temp folder the process runs in, made on its first start.
    cwd: String,
    /// The drill the rest of this is about (`drill_id`), if any.
    drill: Option(String),
    /// The process has been told about this drill (the prompt, the cases).
    primed: Bool,
    /// The code as last seen, and when it last changed.
    code: String,
    changed_at: Int,
    /// The code the last turn carried, so the next one can say what changed.
    sent_code: String,
    /// When the last automatic turn went.
    last_auto: Int,
    in_flight: Option(InFlight),
    /// A turn wanted while another was out: sent when its reply is in.
    pending: Option(Reason),
    /// A run's result not yet told.
    run_news: Option(String),
    /// No automatic turns; the ask key still works.
    muted: Bool,
    /// What it said about this drill, newest first, silences left out.
    said: List(Said),
    /// How far back the strip shows: 0 the newest.
    back: Int,
    /// Which page of a reply too long for the strip is up (`h`).
    page: Int,
    /// The record's summary for this drill, from earlier sittings.
    record: String,
    /// Where the live code is read from, and its last stamp.
    watch: Option(String),
    stamp: String,
    /// When the live file was last looked at.
    looked_at: Int,
    turns: Int,
    /// Deaths in a row: past `max_attempts` the coach gives up.
    failures: Int,
    /// What runs: `command()` as it was when the coach was made.
    command: #(String, List(String)),
    /// The concept session the drill is a step of, if it is one.
    concept: Option(Brief),
    /// The help level in force, `+`/`-` included: in a concept session,
    /// or on a track's drill that counts towards a concept. None (any other
    /// drill): the coach speaks as it always has.
    help: Option(Int),
    /// The issue the coach last named on this drill (a hint or an error),
    /// and how many replies in a row have named it: from 2, the next turn
    /// says REPEAT. A new drill starts over.
    issue: Option(Issue),
    repeats: Int,
    /// When an idle-time hint arrived (`sys.now_ms`): the strip lights up
    /// for `flash_ms`, so a hint nobody asked for is seen.
    flash_at: Option(Int),
  )
}

/// What a hint or an error is about, to tell when the coach names the same
/// thing again: the line it names and its first few key words.
pub type Issue {
  Issue(line: Option(Int), words: List(String))
}

/// How long the strip lights up when an idle-time hint arrives.
pub const flash_ms = 2000

/// Seconds of stillness after a change before an automatic turn.
pub const idle_ms = 3000

/// The least time between two automatic turns. A turn takes 1.5–2 s on
/// Haiku, so this is about the learner's attention, not the coach's speed.
pub const auto_gap_ms = 20_000

/// A turn not answered by then is given up, and the process restarted.
pub const timeout_ms = 45_000

/// How often the live file is looked at.
pub const look_ms = 250

/// Restarts after the process dies, before the coach gives up.
pub const max_attempts = 3

/// Changed lines past which a reply is about older code.
pub const stale_lines = 3

/// A coach, off if `GLEAMDRILL_COACH=0` or nothing can run it.
pub fn new() -> Coach {
  let process = case configured() {
    True -> NotStarted
    False -> Off
  }
  Coach(..blank(process), command: command())
}

pub fn blank(process: Process) -> Coach {
  Coach(
    process:,
    cwd: "",
    drill: None,
    primed: False,
    code: "",
    changed_at: 0,
    sent_code: "",
    last_auto: 0,
    in_flight: None,
    pending: None,
    run_news: None,
    muted: False,
    said: [],
    back: 0,
    page: 0,
    record: "",
    watch: None,
    stamp: "",
    looked_at: 0,
    turns: 0,
    failures: 0,
    command: #("", []),
    concept: None,
    help: None,
    issue: None,
    repeats: 0,
    flash_at: None,
  )
}

pub fn is_off(c: Coach) -> Bool {
  c.process == Off
}

fn configured() -> Bool {
  case sys.env("GLEAMDRILL_COACH") {
    Ok("0") | Ok("off") | Ok("false") -> False
    _ ->
      case sys.env("GLEAMDRILL_COACH_CMD") {
        Ok(_) -> True
        Error(Nil) -> sys.which("claude")
      }
  }
}

/// A drill's name in the record: its title and language, as a file name.
pub fn drill_id(title: String, language: problem.Language) -> String {
  slug(title) <> "." <> problem.language_slug(language)
}

fn slug(text: String) -> String {
  text
  |> string.lowercase
  |> string.to_graphemes
  |> list.map(fn(c) {
    case string.contains("abcdefghijklmnopqrstuvwxyz0123456789", c) {
      True -> c
      False -> "-"
    }
  })
  |> string.concat
  |> string.split("-")
  |> list.filter(fn(part) { part != "" })
  |> string.join("-")
}

/// Starts on a drill: what was said about the last one goes, and the
/// process, which knows the last drill, is to be restarted fresh.
pub fn for_drill(
  c: Coach,
  id: String,
  code: String,
  now: Int,
  concept: Option(Brief),
) -> Coach {
  Coach(
    ..blank(c.process),
    cwd: c.cwd,
    muted: c.muted,
    failures: c.failures,
    command: c.command,
    drill: Some(id),
    code:,
    sent_code: code,
    changed_at: now,
    record: summarize(read_record(id)),
    concept:,
    help: c.help,
  )
}

/// The code as seen now: if it changed, when.
pub fn saw(c: Coach, code: String, now: Int) -> Coach {
  case code == c.code {
    True -> c
    False -> Coach(..c, code:, changed_at: now, back: 0, page: 0)
  }
}

/// The reply the strip shows: the newest, or one `back` steps older.
pub fn shown(c: Coach) -> Option(Said) {
  list.drop(c.said, c.back) |> list.first |> option.from_result
}

/// Whether a turn is out.
pub fn thinking(c: Coach) -> Bool {
  option.is_some(c.in_flight)
}

// --- when to speak ----------------------------------------------------------------

/// How much the coach gives, by the help level (plan §6).
pub type Band {
  /// 7-10: speaks after a pause and after every run; names the line, says
  /// what is wrong and why, at most one line of code.
  Full
  /// 3-6: speaks after a failing run only; a nudge or a question toward the
  /// idea, no code, no line number unless asked.
  Nudge
  /// 0-2: never on its own; it answers the ask key only (at 0, with a
  /// question back).
  Quiet
}

pub fn band(help: Int) -> Band {
  case help {
    _ if help >= 7 -> Full
    _ if help >= 3 -> Nudge
    _ -> Quiet
  }
}

/// What may make the coach speak.
pub type Trigger {
  /// The code changed and sat still.
  Paused
  RunPassed
  RunFailed
  /// The ask key: always answered.
  AskKey
}

/// Whether the coach speaks on `trigger` at help level `help` (None: not a
/// concept session, where it speaks on every one). Muting is apart.
pub fn speaks(help: Option(Int), trigger: Trigger) -> Bool {
  case trigger, option.map(help, band) {
    AskKey, _ -> True
    _, None | _, Some(Full) -> True
    RunFailed, Some(Nudge) -> True
    _, _ -> False
  }
}

/// The automatic turn due at `now`, if one is: the code changed since the
/// last turn and has sat still for `idle_ms`, and the last automatic turn
/// was `auto_gap_ms` ago. Never while a turn is out or the coach is muted,
/// nor below help 7 (`speaks`).
pub fn due(c: Coach, now: Int) -> Option(Reason) {
  case c.in_flight, c.pending, c.muted {
    Some(_), _, _ -> None
    None, Some(reason), _ -> Some(reason)
    None, None, True -> None
    None, None, False ->
      case
        speaks(c.help, Paused)
        && c.code != c.sent_code
        && now - c.changed_at >= idle_ms
        && now - c.last_auto >= auto_gap_ms
      {
        True -> Some(Idle)
        False -> None
      }
  }
}

/// A turn is wanted now (a run came back, the ask key, a question before the
/// code): it waits if another is out. A run's turn is automatic, so muting
/// skips it.
pub fn want(c: Coach, reason: Reason) -> Coach {
  case reason, c.muted, c.pending {
    AfterRun, True, _ -> c
    // A follow-up waiting to be told isn't pushed out by a run or a pause:
    // its turn carries the run's news anyway.
    AfterRun, _, Some(FollowUp(..)) | Idle, _, Some(FollowUp(..)) -> c
    // Nor are the learner's own words, by a run, a pause or the ask key.
    AfterRun, _, Some(Talk(_))
    | Idle, _, Some(Talk(_))
    | Asked, _, Some(Talk(_))
    -> c
    _, _, _ -> Coach(..c, pending: Some(reason))
  }
}

/// A run came back: its turn is wanted if the help level speaks on it (at
/// 3-6, only on a failing run; at 0-2, never). A muted coach skips it.
pub fn ran(c: Coach, passed: Bool) -> Coach {
  let trigger = case passed {
    True -> RunPassed
    False -> RunFailed
  }
  case speaks(c.help, trigger) {
    True -> want(c, AfterRun)
    False -> c
  }
}

/// A turn went out at `now` with the code it carried.
pub fn sent(c: Coach, reason: Reason, now: Int) -> Coach {
  Coach(
    ..c,
    in_flight: Some(InFlight(reason, now, c.code)),
    pending: None,
    sent_code: c.code,
    run_news: None,
    primed: True,
    turns: c.turns + 1,
    last_auto: case reason {
      Asked | Clarify(_) | FollowUp(..) | Talk(_) -> c.last_auto
      _ -> now
    },
  )
}

/// The reply to the turn that was out. A silence is not kept. A reply about
/// code that has since changed by more than `stale_lines` is marked stale.
pub fn answered(c: Coach, reply: Reply, now: Int) -> Coach {
  let stale = case c.in_flight {
    Some(flight) -> changed_lines(flight.code, c.code) > stale_lines
    None -> False
  }
  let c = Coach(..c, in_flight: None, failures: 0) |> named(reply)
  case reply.kind {
    Silent -> c
    _ -> Coach(..c, said: [Said(reply, stale, now), ..c.said], back: 0, page: 0)
  }
}

/// The reply's issue taken in: a hint or an error naming the issue named
/// last counts one more time in a row, another starts the count at 1; an
/// "ok" clears it. A silence or a talk answer leaves it as it was.
pub fn named(c: Coach, reply: Reply) -> Coach {
  case reply.kind {
    Hint | Mistake -> {
      let issue = issue_of(reply)
      case c.issue {
        Some(last) ->
          case same_issue(last, issue) {
            True -> Coach(..c, issue: Some(issue), repeats: c.repeats + 1)
            False -> Coach(..c, issue: Some(issue), repeats: 1)
          }
        None -> Coach(..c, issue: Some(issue), repeats: 1)
      }
    }
    Fine -> Coach(..c, issue: None, repeats: 0)
    Silent | Answer -> c
  }
}

/// How many times in a row the coach has named the issue it named last,
/// when that is twice or more (the next turn says REPEAT); 0 otherwise.
pub fn repeated(c: Coach) -> Int {
  case c.repeats >= 2 {
    True -> c.repeats
    False -> 0
  }
}

/// Words too common to tell two issues apart.
const common_words = [
  "the", "and", "but", "not", "you", "your", "this", "that", "with", "for",
  "are", "its", "it's", "was", "has", "have", "had", "line", "here", "then",
  "when", "what", "from", "into", "each", "use", "which", "there", "they",
  "will", "would", "should", "can", "only", "still", "now", "one", "all",
]

/// A reply's issue: the line it names and its first five key words
/// (lowercased, punctuation around them dropped, common words and numbers
/// left out).
pub fn issue_of(reply: Reply) -> Issue {
  let words =
    reply.text
    |> string.lowercase
    |> string.replace("\n", " ")
    |> string.split(" ")
    |> list.map(trim_word)
    |> list.filter(fn(word) {
      string.length(word) >= 3
      && !list.contains(common_words, word)
      && result.is_error(int.parse(word))
    })
    |> list.take(5)
  Issue(line: reply.line, words:)
}

fn trim_word(word: String) -> String {
  let edge = fn(g) { string.contains("`'\"()[]{},;:!?.", g) }
  word
  |> string.to_graphemes
  |> list.drop_while(edge)
  |> list.reverse
  |> list.drop_while(edge)
  |> list.reverse
  |> string.concat
}

/// Whether two replies name the same issue: the same line (or both none)
/// and a key word in common (two, when neither names a line).
pub fn same_issue(a: Issue, b: Issue) -> Bool {
  let shared = list.count(a.words, list.contains(b.words, _))
  a.line == b.line
  && case a.line {
    Some(_) -> shared >= 1
    None -> shared >= 2
  }
}

/// An idle-time hint arrived at `now`: the strip lights up.
pub fn flash(c: Coach, now: Int) -> Coach {
  Coach(..c, flash_at: Some(now))
}

/// The strip's light, out once `flash_ms` have passed.
pub fn fade(c: Coach, now: Int) -> Coach {
  case c.flash_at {
    Some(at) if now - at >= flash_ms -> Coach(..c, flash_at: None)
    _ -> c
  }
}

/// Whether the strip is lit now.
pub fn flashing(c: Coach) -> Bool {
  option.is_some(c.flash_at)
}

/// The turn out was lost (the process died, or it took too long).
pub fn lost(c: Coach) -> Coach {
  Coach(..c, in_flight: None)
}

/// The process died, or was given up on, at `now`.
pub fn failed(c: Coach, reason: String, now: Int) -> Coach {
  Coach(
    ..lost(c),
    process: Failed(now, reason),
    failures: c.failures + 1,
    primed: False,
  )
}

/// Wait this long after a death before starting again.
pub const restart_ms = 5000

/// Whether the process should be started now: never started, or died a
/// while ago and not too often.
pub fn should_start(c: Coach, now: Int) -> Bool {
  case c.process {
    NotStarted -> True
    Failed(at, _) -> c.failures < max_attempts && now - at >= restart_ms
    Running(_) | Off -> False
  }
}

/// Gave up after too many deaths.
pub fn given_up(c: Coach) -> Bool {
  case c.process {
    Failed(_, _) -> c.failures >= max_attempts
    _ -> False
  }
}

/// The turn out has waited longer than `timeout_ms`.
pub fn timed_out(c: Coach, now: Int) -> Bool {
  case c.in_flight {
    Some(flight) -> now - flight.sent_at > timeout_ms
    None -> False
  }
}

/// One step further back through what was said, round to the newest.
pub fn step_back(c: Coach) -> Coach {
  case c.said {
    [] -> c
    said -> Coach(..c, back: { c.back + 1 } % list.length(said), page: 0)
  }
}

/// The next page of a reply too long for the strip.
pub fn next_page(c: Coach) -> Coach {
  Coach(..c, page: c.page + 1)
}

/// `text` wrapped at `width` in pages of `rows` rows. Every page but the
/// last ends its last row with `marker` ("… h more"), the words that don't
/// fit beside it going on to the next page.
pub fn pages(
  text: String,
  width: Int,
  rows: Int,
  marker: String,
) -> List(List(String)) {
  let rows = int.max(1, rows)
  let wrapped = etext.wrap(text, int.max(1, width))
  case list.length(wrapped) > rows {
    False -> [wrapped]
    True -> {
      let head = list.take(wrapped, rows - 1)
      let rest = list.drop(wrapped, rows - 1) |> string.join(" ")
      let room = int.max(1, width - string.length(marker) - 1)
      case etext.wrap(rest, room) {
        [last] -> [list.append(head, [last])]
        [last, ..more] -> [
          list.append(head, [last <> " " <> marker]),
          ..pages(string.join(more, " "), width, rows, marker)
        ]
        [] -> [head]
      }
    }
  }
}

// --- what a turn says -------------------------------------------------------------

/// Everything the coach is told in one turn.
pub type Turn {
  Turn(
    reason: Reason,
    /// The drill is new to the process: the prompt and cases go first.
    first: Bool,
    problem: Problem,
    code: String,
    previous: String,
    run: Option(String),
    record: String,
    /// The concept session this drill is a step of.
    concept: Option(Brief),
    /// The help level in force (concept sessions only).
    help: Option(Int),
    /// No question of the check for understanding has been answered yet.
    first_question: Bool,
    /// The coach has named the same issue this many times in a row (2 or
    /// more), so this turn says REPEAT; 0 for none.
    repeat: Int,
  )
}

/// The help level's line for a turn: the level, and what it means for
/// this turn.
pub fn help_text(help: Int, reason: Reason, first_question: Bool) -> String {
  let level = "HELP: " <> int.to_string(help) <> "/10. "
  case reason, band(help) {
    // The clarify chat: at 7 and up the first answer offers the edge cases;
    // at 3 and below it answers what is asked and nothing more.
    Clarify(_), Full if first_question ->
      level
      <> "In this first answer, also name the edge cases the tests check that the learner hasn't mentioned."
    Clarify(_), _ if help <= 3 ->
      level
      <> "Answer only what is asked; volunteer nothing, not even a missed edge case."
    Clarify(_), _ -> level <> "Answer what is asked."
    // Talking: at 0-2 a question back comes first.
    Talk(_), Quiet ->
      level
      <> "Lead with a question back that points the learner toward the answer; then at most a short hint, no code."
    Talk(_), Nudge ->
      level
      <> "Answer what they said, briefly: no code, and no line number unless they asked."
    Talk(_), Full ->
      level <> "Answer what they said directly; at most one line of code."
    _, Full ->
      level
      <> "Name the line, say what is wrong and why; at most one line of code."
    _, Nudge ->
      level
      <> "A nudge or a question toward the idea: no code, and no line number unless the learner asked."
    Asked, Quiet if help == 0 ->
      level
      <> "Answer with a question back that leads the learner to the idea, never the answer."
    _, Quiet -> level <> "Answer briefly what is asked: no code."
  }
}

/// The turn as the coach reads it: compact, as every token is paid for.
pub fn turn_text(t: Turn) -> String {
  let p = t.problem
  let intro = case t.first {
    False -> []
    True ->
      list.flatten([
        [
          "DRILL: "
            <> p.title
            <> " ("
            <> problem.language_label(p.language)
            <> ")",
          "PROMPT: " <> clip(prompt_text(p), 1500),
        ],
        case p.check {
          Some(check) -> ["TESTS:\n" <> cases(check.harness)]
          None -> []
        },
        case plan(p) {
          "" -> []
          text -> ["PLAN (the intended steps; never recite them):\n" <> text]
        },
        case t.record {
          "" -> []
          text -> ["LEARNER'S RECORD ON THIS DRILL: " <> text]
        },
        case t.concept {
          Some(Brief(record: "", ..)) | None -> []
          Some(brief) -> [
            "LEARNER'S RECORD ON THIS CONCEPT (use it to see what they keep "
            <> "getting wrong): "
            <> brief.record,
          ]
        },
        case t.concept {
          Some(Brief(memory: "", ..)) | None -> []
          Some(brief) -> [
            "MEMORY PAGE (from the coach daemon; 'My notes' is the learner's "
            <> "own words):\n"
            <> brief.memory,
          ]
        },
      ])
  }
  // Every turn of a session says which concept, so the coach keeps the
  // idea in view rather than only the drill.
  let session = case t.concept {
    Some(Brief(of: 0, ..) as brief) -> [
      "CONCEPT: "
      <> brief.title
      <> " ("
      <> brief.summary
      <> "); this track drill practises it",
    ]
    Some(brief) -> [
      "CONCEPT SESSION: "
      <> brief.title
      <> " ("
      <> brief.summary
      <> "), step "
      <> int.to_string(brief.step)
      <> " of "
      <> int.to_string(brief.of),
    ]
    None -> []
  }
  let level = case t.help {
    Some(help) -> [help_text(help, t.reason, t.first_question)]
    None -> []
  }
  let repeat = case t.reason, t.repeat >= 2 {
    Clarify(_), _ | Talk(_), _ | _, False -> []
    _, True -> [repeat_text(t.repeat)]
  }
  let event = case t.reason {
    Idle -> "EVENT: the learner paused typing"
    AfterRun -> "EVENT: the learner ran the tests"
    Asked -> "EVENT: the learner asked for a hint (answer, don't be silent)"
    Clarify(question) ->
      "EVENT: CLARIFY. Before coding, the learner says, as to an interviewer: \""
      <> clip(question, 600)
      <> "\""
    FollowUp(_, ask) ->
      "EVENT: FOLLOW-UP. The learner's code passed, and the interviewer adds: \""
      <> clip(ask, 400)
      <> "\" The learner took it on; the code stays and the tests grew. "
      <> "Don't solve it. New tests:\n"
      <> follow_up_cases(t.problem)
    Talk(text) -> "EVENT: TALK — the learner says: " <> clip(text, 600)
  }
  let run = case t.run {
    Some(text) -> ["LAST RUN: " <> text]
    None -> []
  }
  let change = case t.first, diff(t.previous, t.code) {
    True, _ | _, "" -> []
    False, text -> ["CHANGED SINCE LAST TURN:\n" <> text]
  }
  let ask = case t.reason {
    Clarify(_) ->
      "Answer as the interviewer, in the CLARIFY form: "
      <> "{\"kind\":\"answer\",\"text\":\"...\"}"
    Talk(_) ->
      "Answer as their coach, in the TALK form: "
      <> "{\"kind\":\"answer\",\"text\":\"...\"}"
    _ -> "Reply with the JSON object only."
  }
  list.flatten([
    intro,
    session,
    level,
    repeat,
    [event],
    run,
    change,
    ["CODE:\n" <> numbered(t.code)],
    [ask],
  ])
  |> string.join("\n\n")
}

/// The REPEAT line of a turn: the coach has named the same issue `times`
/// times in a row and the learner hasn't fixed it.
pub fn repeat_text(times: Int) -> String {
  "REPEAT: you have told them this "
  <> int.to_string(times)
  <> " times; say it bluntly with the fix in one line of code."
}

/// The system prompt: what the coach is and how it answers.
pub fn system_prompt() -> String {
  "You are a coach for coding-interview practice. The learner types a drill "
  <> "in their editor; you see their code as it changes, and each test run. "
  <> "Rules:\n"
  <> "- Never write the solution, and never more than one line of code.\n"
  <> "- Name ONLY the single most important problem (a forgotten step, an "
  <> "off-by-one, a lost pointer, a wrong base case, a wrong return value), "
  <> "naming its line. One issue per reply: never a second one, never "
  <> "\"Also, ...\". The next turn can take the next issue.\n"
  <> "- At most two short sentences, 25 words and about 200 characters in "
  <> "all: a hard limit. No preamble, no praise.\n"
  <> "- Say what is wrong and why; let the learner find the fix.\n"
  <> "- Prefer silent when the learner is mid-line, still sketching, or on "
  <> "track. Don't repeat a hint you gave unless a run shows it still matters.\n"
  <> "- After a run: if cases fail, say why the main one fails in terms of "
  <> "their code. If all pass, kind ok with a short note, or silent.\n"
  <> "- When the learner asks, answer with hint, error or ok, never silent.\n"
  <> "Reply with ONLY one JSON object and nothing else, no code fences:\n"
  <> "{\"kind\":\"silent\"|\"hint\"|\"error\"|\"ok\",\"line\":<line number or null>,\"text\":\"...\"}\n"
  <> "error: a bug that will fail a test. hint: a nudge toward the next step. "
  <> "ok: on track or passing. silent: nothing worth saying (text \"\").\n"
  <> help_prompt()
  <> repeat_prompt()
  <> "FOLLOW-UP turns: the learner's code passed and the interviewer asked "
  <> "for more; new tests check it. Say in one short sentence which new test "
  <> "fails and what it measures, as a hint, never the technique or code.\n"
  <> clarify_prompt()
  <> "\n"
  <> talk_prompt()
}

/// The system prompt's part for the help level, which concept sessions put
/// in every turn (`HELP: N/10`) rather than here, as this is fixed when the
/// process starts.
pub fn help_prompt() -> String {
  "HELP LEVEL: a turn may say HELP: N/10, how much help the learner gets "
  <> "now; follow it over the rules above. 7-10: name the line, what is "
  <> "wrong and why, at most one line of code. 3-6: a nudge or a question "
  <> "toward the idea, no code, no line number unless asked. 0-2: you are "
  <> "only asked when the learner presses for help; answer briefly, and at "
  <> "0 answer with a question that leads them, never the answer. In "
  <> "CLARIFY turns the HELP line says whether to offer edge cases. With no "
  <> "HELP line, the rules above stand as written.\n"
}

/// The system prompt's part for REPEAT: the learner hasn't acted on the
/// same issue, named twice or more in a row.
pub fn repeat_prompt() -> String {
  "REPEAT: a turn may say REPEAT: you have told them this N times. They "
  <> "have not fixed the issue you keep naming. Say it bluntly, naming the "
  <> "line, and give the fix as one line of code. REPEAT overrides the HELP "
  <> "level and the rule against giving the fix.\n"
}

/// The system prompt's part for a CLARIFY turn: the check for understanding
/// before the code, where the coach is the interviewer.
pub fn clarify_prompt() -> String {
  "CLARIFY turns come before the learner writes code: they restate the "
  <> "problem or ask what they would ask an interviewer. Answer as the "
  <> "interviewer would:\n"
  <> "- Answer from the prompt and the test cases (\"Can the list be empty?\" "
  <> "-> say whether a case has an empty list and what it expects).\n"
  <> "- If their restatement is right, say so briefly; if it misses something "
  <> "(an edge case, the return value), say what.\n"
  <> "- Never reveal the approach, the algorithm, the bug or any code, even "
  <> "if asked; say that is for them to work out.\n"
  <> "- One or two short sentences.\n"
  <> "Reply with ONLY {\"kind\":\"answer\",\"text\":\"...\"}."
}

/// The system prompt's part for a TALK turn: the learner talking to the
/// coach mid-problem, from the talk box.
pub fn talk_prompt() -> String {
  "TALK turns (EVENT: TALK) come any time during the drill: the learner "
  <> "is talking to you, their coach, mid-problem. Answer what they said "
  <> "directly and conversationally:\n"
  <> "- At most about 3 short sentences (this, not the two-sentence limit "
  <> "above, holds for TALK turns).\n"
  <> "- You may explain concepts and the language's APIs (JavaScript/"
  <> "TypeScript's, or the drill's language), and say whether an idea or "
  <> "approach works and why.\n"
  <> "- Never write the full solution; at most one line of code.\n"
  <> "- Follow the HELP line when there is one: at 0-2, lead with a question "
  <> "back. With no HELP line, answer plainly.\n"
  <> "Reply with ONLY {\"kind\":\"answer\",\"text\":\"...\"}."
}

/// A follow-up harness's own cases, one per line as written there: the
/// lines whose label starts `follow-up`.
pub fn follow_up_cases(p: Problem) -> String {
  case p.check {
    Some(check) ->
      string.split(check.harness, "\n")
      |> list.filter(fn(line) { string.contains(line, "[\"follow-up") })
      |> list.map(fn(line) { "- " <> clip(string.trim(line), 300) })
      |> string.join("\n")
    None -> ""
  }
}

/// The code, numbered as the learner sees it.
pub fn numbered(code: String) -> String {
  let rows = string.split(code, "\n")
  let width = string.length(int.to_string(list.length(rows)))
  rows
  |> list.index_map(fn(row, i) {
    string.pad_start(int.to_string(i + 1), width, " ") <> "| " <> row
  })
  |> string.join("\n")
}

/// The lines between what two versions share at the start and at the end:
/// `-n: old` and `+n: new`, at most eight. "" when nothing changed.
pub fn diff(before: String, after: String) -> String {
  case before == after {
    True -> ""
    False -> {
      let #(start, old, new) = middle(before, after)
      let removed =
        list.index_map(old, fn(row, i) {
          "-" <> int.to_string(start + i + 1) <> ": " <> row
        })
      let added =
        list.index_map(new, fn(row, i) {
          "+" <> int.to_string(start + i + 1) <> ": " <> row
        })
      let all = list.append(removed, added)
      let shown = list.take(all, 8)
      let more = list.length(all) - list.length(shown)
      list.append(shown, case more > 0 {
        True -> ["… " <> int.to_string(more) <> " more changed lines"]
        False -> []
      })
      |> string.join("\n")
    }
  }
}

/// How many lines differ between two versions.
pub fn changed_lines(before: String, after: String) -> Int {
  case before == after {
    True -> 0
    False -> {
      let #(_, old, new) = middle(before, after)
      int.max(list.length(old), list.length(new))
    }
  }
}

/// Where the versions start to differ, and what each has from there up to
/// the lines they end on alike.
fn middle(before: String, after: String) -> #(Int, List(String), List(String)) {
  let old = string.split(before, "\n")
  let new = string.split(after, "\n")
  let start = shared(old, new, 0)
  let old = list.drop(old, start)
  let new = list.drop(new, start)
  let end =
    int.min(
      shared(list.reverse(old), list.reverse(new), 0),
      int.min(list.length(old), list.length(new)),
    )
  #(
    start,
    list.take(old, list.length(old) - end),
    list.take(new, list.length(new) - end),
  )
}

fn shared(a: List(String), b: List(String), n: Int) -> Int {
  case a, b {
    [x, ..a], [y, ..b] if x == y -> shared(a, b, n + 1)
    _, _ -> n
  }
}

/// A run's result in a line or two: which cases failed and how, or the
/// error. None while nothing has run.
pub fn run_text(run: web.RunState) -> Option(String) {
  case run {
    web.Ran(web.Cases(results), _) -> {
      let failed = list.filter(results, fn(c) { !c.passed })
      let passed = list.length(results) - list.length(failed)
      let head =
        int.to_string(passed)
        <> "/"
        <> int.to_string(list.length(results))
        <> " passed"
      Some(case failed {
        [] -> head
        _ ->
          head
          <> ". Failed: "
          <> {
            list.take(failed, 3)
            |> list.map(fn(c) {
              "\""
              <> c.label
              <> "\" expected "
              <> clip(c.expected, 80)
              <> ", got "
              <> clip(c.actual, 80)
            })
            |> string.join("; ")
          }
      })
    }
    web.Ran(web.Errored(error), _) ->
      Some(
        error.phase
        <> " error"
        <> case error.line {
          Some(line) -> " on line " <> int.to_string(line)
          None -> ""
        }
        <> ": "
        <> clip(error.message, 300),
      )
    web.Ran(web.TimedOut, _) -> Some("timed out (a loop that never ends?)")
    web.RunIdle | web.Running(_, _) -> None
  }
}

/// The harness's cases, as `label: call → expected` where they can be read
/// (the TypeScript harnesses' `[label, show(expected), attempt(() => call)]`
/// rows); otherwise the harness from its `run` on, cut short.
pub fn cases(harness: String) -> String {
  let rows =
    string.split(harness, "\n")
    |> list.filter_map(case_row)
  case rows {
    [] -> clip(from_run(harness), 1200)
    _ -> string.join(list.map(rows, fn(row) { "- " <> row }), "\n")
  }
}

fn case_row(line: String) -> Result(String, Nil) {
  let line = string.trim(line)
  case line {
    "[\"" <> rest -> ts_case(rest)
    "__case__(\"" <> rest -> python_case(rest)
    _ -> Error(Nil)
  }
}

/// `["label", show(expected), attempt(() => call)],`
fn ts_case(rest: String) -> Result(String, Nil) {
  use #(label, rest) <- result.try(string.split_once(rest, "\", show("))
  use #(expected, call) <- result.try(string.split_once(
    rest,
    "), attempt(() => ",
  ))
  let call = case string.ends_with(call, ")],") {
    True -> string.drop_end(call, 3)
    False ->
      case string.ends_with(call, ")]") {
        True -> string.drop_end(call, 2)
        False -> call
      }
  }
  Ok(label <> ": " <> clip(call, 100) <> " → " <> clip(expected, 80))
}

/// `__case__("call", expected, call)`: the label is the call.
fn python_case(rest: String) -> Result(String, Nil) {
  use #(label, rest) <- result.try(string.split_once(rest, "\", "))
  let tail = ", " <> label <> ")"
  case string.ends_with(rest, tail) {
    True ->
      Ok(
        clip(label, 100)
        <> " → "
        <> clip(string.drop_end(rest, string.length(tail)), 80),
      )
    False -> Error(Nil)
  }
}

fn from_run(harness: String) -> String {
  let marks = ["export function run", "def run", "pub fn run", "func Run"]
  let from =
    list.find_map(marks, fn(mark) {
      string.split_once(harness, mark)
      |> result.map(fn(pair) { mark <> pair.1 })
    })
    |> result.unwrap(harness)
  string.split(from, "\n")
  |> list.filter(fn(row) { string.trim(row) != "" })
  |> string.join("\n")
}

/// The plan's steps with their hints and whys, and a pattern's per-line
/// notes when there is one.
pub fn plan(p: Problem) -> String {
  let walk =
    list.find_map(p.approach, fn(stage) {
      case stage {
        problem.Walk(steps) -> Ok(steps)
        _ -> Error(Nil)
      }
    })
    |> result.unwrap([])
    |> list.index_map(fn(step, i) {
      int.to_string(i + 1)
      <> ". "
      <> step.step
      <> case step.hint {
        "" -> ""
        hint -> " | hint: " <> hint
      }
      <> case step.why {
        "" -> ""
        why -> " | why: " <> why
      }
    })
  let notes = case p.patterns {
    [pattern, ..] ->
      list.map(pattern.notes, fn(note) {
        "- "
        <> note.pseudo
        <> case note.hint {
          "" -> ""
          hint -> " | " <> hint
        }
      })
    [] -> []
  }
  clip(string.join(list.append(walk, notes), "\n"), 1500)
}

fn prompt_text(p: Problem) -> String {
  // The drills' prompts are written as HTML, whether or not they say so.
  strip_tags(p.prompt)
  |> string.replace("&lt;", "<")
  |> string.replace("&gt;", ">")
  |> string.replace("&quot;", "\"")
  |> string.replace("&#39;", "'")
  |> string.replace("&amp;", "&")
}

pub fn strip_tags(html: String) -> String {
  case string.split_once(html, "<") {
    Error(Nil) -> html
    Ok(#(before, rest)) ->
      case string.split_once(rest, ">") {
        Ok(#(_, after)) -> before <> strip_tags(after)
        Error(Nil) -> before
      }
  }
}

fn clip(text: String, most: Int) -> String {
  case string.length(text) > most {
    True -> string.slice(text, 0, most) <> "…"
    False -> text
  }
}

// --- reading a reply --------------------------------------------------------------

/// The reply in what the coach wrote: the first JSON object in it that reads
/// as one, code fences and chatter around it ignored. Error for anything
/// else, which the app drops.
pub fn parse_reply(raw: String) -> Result(Reply, Nil) {
  objects(string.to_graphemes(raw), [])
  |> list.find_map(fn(candidate) {
    json.parse(candidate, reply_decoder()) |> result.replace_error(Nil)
  })
  |> result.try(fn(reply) {
    case reply.kind, string.trim(trim_also(reply.text)) {
      Silent, _ -> Ok(Reply(..reply, text: ""))
      _, "" -> Error(Nil)
      _, text -> Ok(Reply(..reply, text:))
    }
  })
}

/// The reply up to a sentence that starts "Also": one issue per reply, as
/// the system prompt asks, even when the coach adds a second. A reply that
/// is only that sentence is kept whole.
pub fn trim_also(text: String) -> String {
  case also_at(text, string.lowercase(text), 0) {
    Ok(cut) if cut > 0 -> string.trim_end(string.slice(text, 0, cut))
    _ -> text
  }
}

/// Where the first sentence starting "also" begins, in graphemes from the
/// start of `lower` (the text lowercased), searched from `from`: after `.`,
/// `!`, `?` or a line break, and followed by something other than a letter
/// or a hyphen.
fn also_at(text: String, lower: String, from: Int) -> Result(Int, Nil) {
  case string.split_once(string.drop_start(lower, from), "also") {
    Error(Nil) -> Error(Nil)
    Ok(#(before, after)) -> {
      let at = from + string.length(before)
      let head = string.trim_end(string.slice(text, 0, at))
      let starts =
        at == 0
        || string.ends_with(head, ".")
        || string.ends_with(head, "!")
        || string.ends_with(head, "?")
        || is_break(string.slice(text, 0, at))
      let word_ends = case string.first(after) {
        Ok(next) -> !is_letter(next) && next != "-"
        Error(Nil) -> True
      }
      case starts && word_ends {
        True -> Ok(at)
        False -> also_at(text, lower, at + 4)
      }
    }
  }
}

/// Whether `text` ends in a line break, spaces after it aside.
fn is_break(text: String) -> Bool {
  string.trim_end(string.replace(text, "\n", "¶")) |> string.ends_with("¶")
}

fn is_letter(g: String) -> Bool {
  string.lowercase(g) != string.uppercase(g)
}

fn reply_decoder() -> decode.Decoder(Reply) {
  let kind =
    decode.string
    |> decode.then(fn(word) {
      case string.lowercase(string.trim(word)) {
        "silent" -> decode.success(Silent)
        "hint" -> decode.success(Hint)
        "error" -> decode.success(Mistake)
        "ok" -> decode.success(Fine)
        _ -> decode.failure(Silent, "kind")
      }
    })
  // A number, a number written as a string, or nothing.
  let line =
    decode.one_of(decode.int |> decode.map(Some), [
      decode.string |> decode.map(fn(s) { int.parse(s) |> option.from_result }),
      decode.success(None),
    ])
  use kind <- decode.field("kind", kind)
  use line <- decode.optional_field("line", None, line)
  use text <- decode.optional_field("text", "", decode.string)
  decode.success(Reply(kind:, line:, text:))
}

/// Every balanced `{…}` in the text, in order, strings minded.
fn objects(chars: List(String), found: List(String)) -> List(String) {
  case chars {
    [] -> list.reverse(found)
    ["{", ..] ->
      case balanced(chars, 0, False, False, []) {
        Ok(#(object, rest)) -> objects(rest, [object, ..found])
        Error(Nil) -> list.reverse(found)
      }
    [_, ..rest] -> objects(rest, found)
  }
}

fn balanced(
  chars: List(String),
  depth: Int,
  in_string: Bool,
  escaped: Bool,
  taken: List(String),
) -> Result(#(String, List(String)), Nil) {
  case chars {
    [] -> Error(Nil)
    [c, ..rest] -> {
      let taken = [c, ..taken]
      case in_string, escaped, c {
        True, True, _ -> balanced(rest, depth, True, False, taken)
        True, False, "\\" -> balanced(rest, depth, True, True, taken)
        True, False, "\"" -> balanced(rest, depth, False, False, taken)
        True, False, _ -> balanced(rest, depth, True, False, taken)
        False, _, "\"" -> balanced(rest, depth, True, False, taken)
        False, _, "{" -> balanced(rest, depth + 1, False, False, taken)
        False, _, "}" ->
          case depth - 1 {
            0 -> Ok(#(string.concat(list.reverse(taken)), rest))
            d -> balanced(rest, d, False, False, taken)
          }
        False, _, _ -> balanced(rest, depth, False, False, taken)
      }
    }
  }
}

pub fn kind_name(kind: Kind) -> String {
  case kind {
    Silent -> "silent"
    Hint -> "hint"
    Mistake -> "error"
    Fine -> "ok"
    Answer -> "answer"
  }
}

pub fn reason_name(reason: Reason) -> String {
  case reason {
    Idle -> "idle"
    AfterRun -> "run"
    Asked -> "asked"
    Clarify(_) -> "clarify"
    FollowUp(..) -> "follow-up"
    Talk(_) -> "talk"
  }
}

/// The interviewer's answer in what the coach wrote: the text of the first
/// JSON object with a `text` field, or else the reply itself, fences and
/// blank lines trimmed. Error when there is nothing to show.
pub fn parse_answer(raw: String) -> Result(String, Nil) {
  let text_field = {
    use text <- decode.field("text", decode.string)
    decode.success(text)
  }
  let found =
    objects(string.to_graphemes(raw), [])
    |> list.find_map(fn(candidate) {
      json.parse(candidate, text_field) |> result.replace_error(Nil)
    })
  let text = case found {
    Ok(text) -> text
    Error(Nil) ->
      string.split(raw, "\n")
      |> list.filter(fn(row) { !string.starts_with(string.trim(row), "```") })
      |> string.join("\n")
  }
  case string.trim(text) {
    "" -> Error(Nil)
    text -> Ok(text)
  }
}

// --- the memory page --------------------------------------------------------------

/// The most of a concept's memory page the coach is shown, in characters.
pub const memory_most = 6000

/// The memory page's file name for a concept, without `.md`, as coachd
/// names it (`coachd/src/coachd/memory.gleam`): `/`, `\` and NUL become
/// `_`, and `""`, `.` and `..` get a `_` in front.
pub fn memory_name(concept: String) -> String {
  let name =
    concept
    |> string.replace("/", "_")
    |> string.replace("\\", "_")
    |> string.replace("\u{0}", "_")
  case name {
    "" | "." | ".." -> "_" <> name
    _ -> name
  }
}

/// `$XDG_DATA_HOME/gleamdrill/memory/<name>.md`, the page coachd writes.
pub fn memory_path(concept: String) -> String {
  sys.data_dir() <> "/memory/" <> memory_name(concept) <> ".md"
}

/// The concept's memory page, capped for the coach; "" when there is none
/// or it can't be read.
pub fn read_memory(concept: String) -> String {
  case sys.read_file(memory_path(concept)) {
    Ok(page) -> cap_memory(page, memory_most)
    Error(Nil) -> ""
  }
}

const memory_cut = "(cut to fit; the learner's notes below are whole)\n\n"

/// The page in at most `most` characters, its `## My notes` section always
/// whole (even when that alone is longer). What goes first: the questions
/// table's rows, oldest (lowest) first, then lines from the bottom of the
/// rest (the judge's notes before the score at the top).
pub fn cap_memory(page: String, most: Int) -> String {
  case string.length(page) <= most {
    True -> page
    False -> {
      let #(head, notes) = split_notes(page)
      let room = most - string.length(notes) - string.length(memory_cut)
      let lines =
        string.split(head, "\n")
        |> drop_rows(room)
        |> keep_top(room)
      case lines {
        [] -> notes
        _ -> string.join(lines, "\n") <> "\n" <> memory_cut <> notes
      }
    }
  }
}

/// The generated part and the `## My notes` section (from its heading to
/// the end), split as coachd splits them.
fn split_notes(page: String) -> #(String, String) {
  case string.starts_with(page, "## My notes") {
    True -> #("", page)
    False ->
      case string.split_once(page, "\n## My notes") {
        Ok(#(before, after)) -> #(before, "## My notes" <> after)
        Error(Nil) -> #(page, "")
      }
  }
}

fn lines_length(lines: List(String)) -> Int {
  string.length(string.join(lines, "\n")) + 1
}

/// Drops the table's rows from the bottom until the lines fit.
fn drop_rows(lines: List(String), room: Int) -> List(String) {
  case lines_length(lines) <= room {
    True -> lines
    False ->
      case drop_last_row(list.reverse(lines), []) {
        Ok(fewer) -> drop_rows(fewer, room)
        Error(Nil) -> lines
      }
  }
}

/// `reversed` minus its first table row (the page's last), back in order.
fn drop_last_row(
  reversed: List(String),
  seen: List(String),
) -> Result(List(String), Nil) {
  case reversed {
    [] -> Error(Nil)
    [line, ..rest] ->
      case is_row(line) {
        True -> Ok(list.append(list.reverse(rest), seen))
        False -> drop_last_row(rest, [line, ..seen])
      }
  }
}

/// A row of the questions table, not its header or the line under it.
fn is_row(line: String) -> Bool {
  string.starts_with(line, "| ") && !string.starts_with(line, "| Question |")
}

/// The lines from the top that fit.
fn keep_top(lines: List(String), room: Int) -> List(String) {
  case lines_length(lines) <= room, list.reverse(lines) {
    True, _ | _, [] -> lines
    False, [_, ..rest] -> keep_top(list.reverse(rest), room)
  }
}

// --- the record -------------------------------------------------------------------

/// `$XDG_DATA_HOME/gleamdrill/coach/<id>.jsonl`.
pub fn record_path(id: String) -> String {
  sys.data_dir() <> "/coach/" <> id <> ".jsonl"
}

/// The record's lines, oldest first; [] when there is none.
pub fn read_record(id: String) -> List(String) {
  case sys.read_file(record_path(id)) {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
}

/// Adds an event to the drill's record.
pub fn log(
  id: String,
  event: String,
  fields: List(#(String, json.Json)),
) -> Nil {
  append_line(
    record_path(id),
    json.object([
      #("t", json.int(sys.now_ms())),
      #("ev", json.string(event)),
      ..fields
    ])
      |> json.to_string,
  )
}

/// Adds an event to the record of the drill the coach is on, with the
/// concept it is a step of, so a concept's steps can be found across the
/// drills' records. Nothing when it is on no drill.
pub fn log_here(
  c: Coach,
  event: String,
  fields: List(#(String, json.Json)),
) -> Nil {
  case c.drill {
    Some(id) ->
      log(id, event, case c.concept {
        Some(brief) -> [#("concept", json.string(brief.id)), ..fields]
        None -> fields
      })
    None -> Nil
  }
}

pub fn log_turn(c: Coach, reason: Reason, code: String) -> Nil {
  log_here(c, "turn", [
    #("reason", json.string(reason_name(reason))),
    #("hash", json.string(hash(code))),
    #("lines", json.int(list.length(string.split(code, "\n")))),
  ])
}

pub fn log_reply(c: Coach, reply: Reply, ms: Int, stale: Bool) -> Nil {
  log_here(c, "reply", [
    #("kind", json.string(kind_name(reply.kind))),
    #("line", json.nullable(reply.line, json.int)),
    #("text", json.string(reply.text)),
    #("ms", json.int(ms)),
    #("stale", json.bool(stale)),
  ])
}

pub fn log_run(c: Coach, run: web.RunState) -> Nil {
  case run {
    web.Ran(web.Cases(results), _) ->
      log_here(c, "run", [
        #("passed", json.int(list.count(results, fn(c) { c.passed }))),
        #("total", json.int(list.length(results))),
        #(
          "failed",
          json.array(
            list.filter(results, fn(c) { !c.passed })
              |> list.map(fn(c) { c.label }),
            json.string,
          ),
        ),
      ])
    web.Ran(web.Errored(error), _) ->
      log_here(c, "run", [
        #("error", json.string(error.phase)),
        #("line", json.nullable(error.line, json.int)),
        #("message", json.string(clip(error.message, 200))),
      ])
    web.Ran(web.TimedOut, _) ->
      log_here(c, "run", [#("error", json.string("timeout"))])
    _ -> Nil
  }
}

type Event {
  ReplyEvent(kind: String, text: String)
  RunEvent(passed: Bool, failed: List(String), error: String)
  Other
}

fn event_decoder() -> decode.Decoder(Event) {
  use ev <- decode.field("ev", decode.string)
  case ev {
    "reply" -> {
      use kind <- decode.field("kind", decode.string)
      use text <- decode.optional_field("text", "", decode.string)
      decode.success(ReplyEvent(kind, text))
    }
    "run" -> {
      use passed <- decode.optional_field("passed", -1, decode.int)
      use total <- decode.optional_field("total", -2, decode.int)
      use failed <- decode.optional_field(
        "failed",
        [],
        decode.list(decode.string),
      )
      use error <- decode.optional_field("error", "", decode.string)
      decode.success(RunEvent(passed == total, failed, error))
    }
    _ -> decode.success(Other)
  }
}

/// The record in a line for the coach: how many hints and errors it gave,
/// how the runs went, and what it said last. "" for a drill with no record.
pub fn summarize(lines: List(String)) -> String {
  let events =
    list.filter_map(lines, fn(line) {
      json.parse(line, event_decoder()) |> result.replace_error(Nil)
    })
  let replies =
    list.filter_map(events, fn(e) {
      case e {
        ReplyEvent(kind, text) -> Ok(#(kind, text))
        _ -> Error(Nil)
      }
    })
  let runs =
    list.filter_map(events, fn(e) {
      case e {
        RunEvent(passed, failed, error) -> Ok(#(passed, failed, error))
        _ -> Error(Nil)
      }
    })
  case replies, runs {
    [], [] -> ""
    _, _ -> {
      let count = fn(kind) { list.count(replies, fn(r) { r.0 == kind }) }
      let passed = list.count(runs, fn(r) { r.0 && r.2 == "" })
      let failing =
        runs
        |> list.flat_map(fn(r) {
          case r.2 {
            "" -> r.1
            error -> [error <> " error"]
          }
        })
        |> list.unique
        |> list.take(3)
      let recent =
        replies
        |> list.filter(fn(r) { r.0 == "hint" || r.0 == "error" })
        |> list.reverse
        |> list.take(2)
        |> list.map(fn(r) { "\"" <> clip(r.1, 120) <> "\"" })
      [
        Some(
          int.to_string(count("hint"))
          <> " hints, "
          <> int.to_string(count("error"))
          <> " errors pointed out; "
          <> int.to_string(list.length(runs))
          <> " runs, "
          <> int.to_string(passed)
          <> " passed",
        ),
        case failing {
          [] -> None
          _ -> Some("failed before: " <> string.join(failing, ", "))
        },
        case recent {
          [] -> None
          _ -> Some("last said: " <> string.join(recent, "; "))
        },
      ]
      |> option.values
      |> string.join(". ")
    }
  }
}

// --- the process ------------------------------------------------------------------

/// The command and its arguments: `GLEAMDRILL_COACH_CMD` through the shell,
/// else `claude` headless on Haiku, no tools, no settings, no MCP servers,
/// nothing saved, stream-json both ways.
pub fn command() -> #(String, List(String)) {
  case sys.env("GLEAMDRILL_COACH_CMD") {
    Ok(cmd) -> #("/bin/sh", ["-c", "exec " <> cmd])
    Error(Nil) -> #("claude", claude_args())
  }
}

pub fn claude_args() -> List(String) {
  [
    "-p",
    "--model",
    "haiku",
    "--effort",
    "low",
    "--input-format",
    "stream-json",
    "--output-format",
    "stream-json",
    "--verbose",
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

/// The question a coach is for when the daemon runs it: the daemon's
/// process id, and the concept, step stem and session.
pub type Remote {
  Remote(daemon: Int, concept: String, stem: String, session: String)
}

@external(javascript, "./coach_ffi.mjs", "start")
fn start_ffi(
  program: String,
  args: List(String),
  cwd: String,
  on_reply: fn(Int, String, Bool) -> Nil,
  on_exit: fn(Int, Int, String) -> Nil,
) -> Result(Int, String)

/// Starts the coach: in the daemon when `remote` says where (and it hasn't
/// failed there on this question), else as a process here in `cwd`. A local
/// process's replies come to `on_reply(id, text, is_error)` and its end to
/// `on_exit(id, code, stderr)`; a remote one's come as the daemon's lines
/// (`remote_id`, `remote_ended`, `remotes_gone`).
pub fn start(
  c: Coach,
  cwd: String,
  remote: Option(Remote),
  on_reply: fn(Int, String, Bool) -> Nil,
  on_exit: fn(Int, Int, String) -> Nil,
) -> Result(Int, String) {
  case remote, c.command {
    Some(r), _ ->
      case fell_back(question(r)) {
        False -> start_remote(r)
        True -> start(c, cwd, None, on_reply, on_exit)
      }
    _, #("", _) -> Error("no command to run")
    _, #(program, args) -> start_ffi(program, args, cwd, on_reply, on_exit)
  }
}

/// The question a remote coach is for, as the daemon names its run.
fn question(r: Remote) -> String {
  r.concept <> "/" <> r.stem <> "/" <> r.session
}

/// `coach_open` to the daemon, with the system prompt; the coach's id, its
/// `req` `c<id>`.
fn start_remote(r: Remote) -> Result(Int, String) {
  let id = fresh_id()
  let req = "c" <> int.to_string(id)
  let open =
    coachd.coach_open_line(
      req:,
      concept: r.concept,
      stem: r.stem,
      session: r.session,
      system: system_prompt(),
    )
  case coachd.send(r.daemon, open) {
    False -> Error("coachd took no input")
    True -> {
      add_remote(
        id,
        req,
        question(r),
        fn(text, reason) {
          coachd.send(
            r.daemon,
            coachd.coach_turn_line(
              req:,
              concept: r.concept,
              stem: r.stem,
              text:,
              reason:,
            ),
          )
        },
        fn() {
          let _ =
            coachd.send(
              r.daemon,
              coachd.coach_close_line(req:, concept: r.concept, stem: r.stem),
            )
          Nil
        },
      )
      Ok(id)
    }
  }
}

/// A turn to the coach, sent for `reason`; False if it is gone.
pub fn send_turn(id: Int, reason: Reason, text: String) -> Bool {
  send_turn_ffi(id, text, reason_name(reason))
}

@external(javascript, "./coach_ffi.mjs", "sendTurn")
fn send_turn_ffi(id: Int, text: String, reason: String) -> Bool

/// A turn to a local process; False if it is gone.
@external(javascript, "./coach_ffi.mjs", "send")
pub fn send(id: Int, text: String) -> Bool

@external(javascript, "./coach_ffi.mjs", "freshId")
fn fresh_id() -> Int

@external(javascript, "./coach_ffi.mjs", "addRemote")
fn add_remote(
  id: Int,
  req: String,
  question: String,
  turn: fn(String, String) -> Bool,
  close: fn() -> Nil,
) -> Nil

/// The id of the daemon's coach `req` (a `coach_reply`), while it is open.
@external(javascript, "./coach_ffi.mjs", "remoteId")
pub fn remote_id(req: String) -> Result(Int, Nil)

/// The daemon's coach `req` is `closed` or hit an `error` (a
/// `coach_status`): its id, now gone. After an error the question's coach
/// runs here.
@external(javascript, "./coach_ffi.mjs", "remoteEnded")
pub fn remote_ended(req: String, status: String) -> Result(Int, Nil)

/// The daemon is gone, and its coaches with it: their ids.
@external(javascript, "./coach_ffi.mjs", "remotesGone")
pub fn remotes_gone() -> List(Int)

/// Whether the question's coach fell back to running here.
@external(javascript, "./coach_ffi.mjs", "fellBack")
fn fell_back(question: String) -> Bool

@external(javascript, "./coach_ffi.mjs", "stop")
pub fn stop(id: Int) -> Nil

@external(javascript, "./coach_ffi.mjs", "isAlive")
pub fn is_alive(id: Int) -> Bool

/// The file's modification time and size, "" when there is none.
@external(javascript, "./coach_ffi.mjs", "stamp")
pub fn stamp(file: String) -> String

@external(javascript, "./coach_ffi.mjs", "appendLine")
fn append_line(file: String, line: String) -> Nil

@external(javascript, "./coach_ffi.mjs", "hash")
pub fn hash(text: String) -> String

/// The nvim/vim arguments that write the buffer to `side` on every change,
/// for an editor that can; [] for any other.
pub fn live_args(program: String, side: String) -> List(String) {
  let name =
    string.split(program, " ")
    |> list.first
    |> result.unwrap(program)
    |> string.split("/")
    |> list.last
    |> result.unwrap(program)
  case name {
    "nvim" | "vim" -> [
      "-c",
      "autocmd TextChanged,TextChangedI <buffer> silent! call writefile(getline(1,'$'), '"
        <> string.replace(side, "'", "''")
        <> "')",
    ]
    _ -> []
  }
}
