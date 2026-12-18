//// The coach: what a turn tells it, how its replies are read, when it is
//// asked, what the record sums up to, its keys, and a whole round trip
//// through a fake coach process standing in for `claude`.

import concepts_list
import etui/geometry
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/content/problem
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/keymap
import gleamdrill_tui/runtime
import gleamdrill_tui/store
import gleamdrill_tui/sys

const prefix = "ctrl+a"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

const ts_harness =
  "import * as solution from \"./solution\";

export function run(): [string, string, string][] {
  const { kthFromEnd } = solution;
  return [
    [\"k = 1 is the last node\", show(6), attempt(() => kthFromEnd(list(1, 6), 1).val)],
    [\"k = n is the head\", show(1), attempt(() => kthFromEnd(list(1, 6), 6).val)],
  ];
}"

fn kth() -> problem.Problem {
  problem.Problem(
    title: "Two pointers · kth node from the end",
    prompt: "<p>Write <code>kthFromEnd(head, k)</code>. <code>1 &lt;= k &lt;= n</code>.</p>",
    prompt_html: False,
    approach: [
      problem.Nudge("two pointers"),
      problem.Walk([
        problem.WalkStep(
          step: "Move ahead k nodes",
          hint: "a gap of k",
          why: "so behind ends k from the end",
          code: [],
        ),
      ]),
    ],
    patterns: [],
    solutions: [],
    language: problem.TypeScript,
    check: Some(problem.Check(
      signature: "kthFromEnd",
      starter: "",
      harness: ts_harness,
      graded: True,
    )),
    quiz: None,
    board: None,
    difficulty: None,
  )
}

fn turn(first: Bool, previous: String, code: String) -> String {
  coach.turn_text(coach.Turn(
    reason: coach.Idle,
    first:,
    problem: kth(),
    code:,
    previous:,
    run: None,
    record: "",
    concept: None,
    help: None,
    first_question: True,
    repeat: 0,
  ))
}

// --- what a turn says -------------------------------------------------------------

pub fn the_first_turn_tells_the_drill_test() -> Nil {
  let text = turn(True, "", "let a = 1\nreturn a")
  assert string.contains(
    text,
    "DRILL: Two pointers · kth node from the end (TypeScript)",
  )
  // Tags gone, entities read.
  assert string.contains(
    text,
    "PROMPT: Write kthFromEnd(head, k). 1 <= k <= n.",
  )
  assert string.contains(
    text,
    "- k = 1 is the last node: kthFromEnd(list(1, 6), 1).val → 6",
  )
  assert string.contains(
    text,
    "1. Move ahead k nodes | hint: a gap of k | why: so behind ends k from the end",
  )
  assert string.contains(text, "EVENT: the learner paused typing")
  assert string.contains(text, "CODE:\n1| let a = 1\n2| return a")
  assert !string.contains(text, "CHANGED")
}

pub fn a_later_turn_sends_the_code_and_what_changed_test() -> Nil {
  let text = turn(False, "a\nb\nc", "a\nB\nc")
  assert !string.contains(text, "DRILL:")
  assert !string.contains(text, "PROMPT:")
  assert string.contains(text, "CHANGED SINCE LAST TURN:\n-2: b\n+2: B")
  assert string.contains(text, "CODE:\n1| a\n2| B\n3| c")
}

pub fn a_run_and_the_record_go_in_the_turn_test() -> Nil {
  let text =
    coach.turn_text(coach.Turn(
      reason: coach.AfterRun,
      first: True,
      problem: kth(),
      code: "x",
      previous: "",
      run: Some("0/2 passed"),
      record: "3 hints",
      concept: None,
      help: None,
      first_question: True,
      repeat: 0,
    ))
  assert string.contains(text, "EVENT: the learner ran the tests")
  assert string.contains(text, "LAST RUN: 0/2 passed")
  assert string.contains(text, "LEARNER'S RECORD ON THIS DRILL: 3 hints")
}

pub fn python_cases_are_read_too_test() -> Nil {
  let harness =
    "try:\n    (f)\nexcept NameError:\n    raise\n__case__(\"f([1, 2])\", [2, 1], f([1, 2]))\n__case__(\"f([])\", [], f([]))"
  assert coach.cases(harness) == "- f([1, 2]) → [2, 1]\n- f([]) → []"
}

pub fn a_harness_it_can_t_read_goes_from_its_run_test() -> Nil {
  let harness =
    "import solution\n\npub fn run() -> List(#(String, String, String)) {\n  [#(\"a\", \"1\", f())]\n}"
  assert coach.cases(harness)
    == "pub fn run() -> List(#(String, String, String)) {\n  [#(\"a\", \"1\", f())]\n}"
}

pub fn the_diff_is_the_middle_that_changed_test() -> Nil {
  assert coach.diff("a\nb", "a\nb") == ""
  assert coach.diff("a\nc", "a\nb\nc") == "+2: b"
  assert coach.diff("a\nb\nc", "a\nc") == "-2: b"
  assert coach.changed_lines("a\nb\nc\nd", "a\nB\nC\nd") == 2
  assert coach.changed_lines("same", "same") == 0
  // Long changes are cut at eight lines.
  let many = string.join(list.repeat("x", 20), "\n")
  assert string.contains(coach.diff("", many), "… 13 more changed lines")
}

pub fn a_run_in_a_line_test() -> Nil {
  let cases =
    web.Ran(
      web.Cases([
        web.CaseResult("one", "1", "1", True),
        web.CaseResult("two", "2", "3", False),
      ]),
      "",
    )
  assert coach.run_text(cases)
    == Some("1/2 passed. Failed: \"two\" expected 2, got 3")
  let error =
    web.Ran(
      web.Errored(web.RunError("runtime", None, Some(4), None, "boom")),
      "",
    )
  assert coach.run_text(error) == Some("runtime error on line 4: boom")
  assert coach.run_text(web.RunIdle) == None
}

// --- reading a reply --------------------------------------------------------------

pub fn a_plain_reply_is_read_test() -> Nil {
  assert coach.parse_reply(
      "{\"kind\":\"hint\",\"line\":3,\"text\":\"save next\"}",
    )
    == Ok(coach.Reply(coach.Hint, Some(3), "save next"))
  assert coach.parse_reply("{\"kind\":\"error\",\"line\":null,\"text\":\"x\"}")
    == Ok(coach.Reply(coach.Mistake, None, "x"))
  assert coach.parse_reply("{\"kind\":\"ok\",\"text\":\"good\"}")
    == Ok(coach.Reply(coach.Fine, None, "good"))
  assert coach.parse_reply("{\"kind\":\"silent\",\"line\":null,\"text\":\"\"}")
    == Ok(coach.Reply(coach.Silent, None, ""))
}

pub fn fences_and_chatter_are_ignored_test() -> Nil {
  let fenced =
    "Here you go:\n```json\n{\"kind\": \"hint\", \"line\": \"7\", \"text\": \"a {brace} in text\"}\n```\nGood luck"
  assert coach.parse_reply(fenced)
    == Ok(coach.Reply(coach.Hint, Some(7), "a {brace} in text"))
  // The first object that reads as a reply.
  assert coach.parse_reply("{\"x\":1} then {\"kind\":\"ok\",\"text\":\"y\"}")
    == Ok(coach.Reply(coach.Fine, None, "y"))
}

pub fn a_malformed_reply_is_dropped_test() -> Nil {
  assert coach.parse_reply("I think line 3 is wrong") == Error(Nil)
  assert coach.parse_reply("{\"kind\":\"shout\",\"text\":\"x\"}") == Error(Nil)
  assert coach.parse_reply("{\"kind\":\"hint\",\"text\":\"  \"}") == Error(Nil)
  assert coach.parse_reply("{\"kind\":\"hint\",\"text\":\"unclosed")
    == Error(Nil)
  assert coach.parse_reply("") == Error(Nil)
}

// --- when it is asked ---------------------------------------------------------------

fn watching(code: String, now: Int) -> coach.Coach {
  coach.Coach(
    ..coach.blank(coach.Running(1)),
    drill: Some("d"),
    code:,
    sent_code: code,
    changed_at: now,
  )
}

pub fn nothing_is_due_until_the_code_changes_and_sits_still_test() -> Nil {
  let c = watching("a", 0)
  assert coach.due(c, 100_000) == None
  let c = coach.saw(c, "ab", 100_000)
  // Still typing.
  assert coach.due(c, 100_000 + coach.idle_ms - 1) == None
  assert coach.due(c, 100_000 + coach.idle_ms) == Some(coach.Idle)
}

pub fn automatic_turns_are_spaced_out_test() -> Nil {
  let c = watching("a", 0) |> coach.saw("ab", 10_000)
  let c = coach.sent(c, coach.Idle, 13_000)
  assert coach.thinking(c)
  // Nothing while a turn is out.
  let c = coach.saw(c, "abc", 14_000)
  assert coach.due(c, 30_000) == None
  let c = coach.answered(c, coach.Reply(coach.Hint, None, "h"), 15_000)
  assert !coach.thinking(c)
  // Changed and still, but the last automatic turn was too recent.
  assert coach.due(c, 13_000 + coach.auto_gap_ms - 1) == None
  assert coach.due(c, 13_000 + coach.auto_gap_ms) == Some(coach.Idle)
}

pub fn a_run_or_a_question_goes_at_once_test() -> Nil {
  let c = watching("a", 0) |> coach.sent(coach.Idle, 1000)
  let c = coach.answered(c, coach.Reply(coach.Silent, None, ""), 2000)
  // Within the gap, with the code unchanged, a run's turn still goes.
  let ran = coach.want(c, coach.AfterRun)
  assert coach.due(ran, 3000) == Some(coach.AfterRun)
  let asked = coach.want(c, coach.Asked)
  assert coach.due(asked, 3000) == Some(coach.Asked)
  // Wanted while one is out: it waits for the reply.
  let busy = coach.sent(c, coach.Idle, 3000) |> coach.want(coach.Asked)
  assert coach.due(busy, 3500) == None
  let free = coach.answered(busy, coach.Reply(coach.Hint, None, "h"), 4000)
  assert coach.due(free, 4000) == Some(coach.Asked)
  // An asked turn doesn't hold back the next automatic one.
  assert coach.sent(free, coach.Asked, 4000).last_auto == 3000
}

pub fn muted_it_speaks_only_when_asked_test() -> Nil {
  let c = coach.Coach(..watching("a", 0), muted: True) |> coach.saw("ab", 1000)
  assert coach.due(c, 100_000) == None
  assert coach.due(coach.want(c, coach.AfterRun), 100_000) == None
  assert coach.due(coach.want(c, coach.Asked), 100_000) == Some(coach.Asked)
}

// --- the help level's bands ------------------------------------------------------------

pub fn the_bands_split_at_7_and_3_test() -> Nil {
  assert list.map([0, 2, 3, 6, 7, 10], coach.band)
    == [
      coach.Quiet,
      coach.Quiet,
      coach.Nudge,
      coach.Nudge,
      coach.Full,
      coach.Full,
    ]
}

pub fn each_band_speaks_on_its_triggers_test() -> Nil {
  let on = fn(help) {
    list.filter(
      [coach.Paused, coach.RunPassed, coach.RunFailed, coach.AskKey],
      coach.speaks(help, _),
    )
  }
  // Not a concept session: as always.
  assert on(None)
    == [coach.Paused, coach.RunPassed, coach.RunFailed, coach.AskKey]
  assert on(Some(10))
    == [coach.Paused, coach.RunPassed, coach.RunFailed, coach.AskKey]
  assert on(Some(5)) == [coach.RunFailed, coach.AskKey]
  assert on(Some(1)) == [coach.AskKey]
}

pub fn idle_turns_come_at_7_and_up_only_test() -> Nil {
  let paused = fn(help) {
    coach.Coach(..watching("a", 0), help:)
    |> coach.saw("ab", 1000)
    |> coach.due(100_000)
  }
  assert paused(None) == Some(coach.Idle)
  assert paused(Some(7)) == Some(coach.Idle)
  assert paused(Some(6)) == None
  assert paused(Some(0)) == None
}

pub fn a_run_s_turn_goes_by_the_band_test() -> Nil {
  let after = fn(help, passed) {
    coach.Coach(..watching("a", 0), help:)
    |> coach.ran(passed)
    |> coach.due(1000)
  }
  assert after(Some(10), True) == Some(coach.AfterRun)
  assert after(Some(10), False) == Some(coach.AfterRun)
  assert after(Some(5), True) == None
  assert after(Some(5), False) == Some(coach.AfterRun)
  assert after(Some(1), False) == None
  // Muted, never.
  assert coach.Coach(..watching("a", 0), muted: True)
    |> coach.ran(False)
    |> coach.due(1000)
    == None
  // The ask key, at every level.
  assert coach.Coach(..watching("a", 0), help: Some(0))
    |> coach.want(coach.Asked)
    |> coach.due(1000)
    == Some(coach.Asked)
}

fn at_help(help: Int, reason: coach.Reason, first_question: Bool) -> String {
  coach.turn_text(coach.Turn(
    reason:,
    first: False,
    problem: kth(),
    code: "x",
    previous: "x",
    run: None,
    record: "",
    concept: None,
    help: Some(help),
    first_question:,
    repeat: 0,
  ))
}

pub fn the_turn_says_the_level_and_what_it_means_test() -> Nil {
  let full = at_help(9, coach.AfterRun, False)
  assert string.contains(full, "HELP: 9/10. Name the line")
  let nudge = at_help(4, coach.Asked, False)
  assert string.contains(nudge, "HELP: 4/10. A nudge or a question")
  assert string.contains(nudge, "no code")
  assert string.contains(at_help(1, coach.Asked, False), "HELP: 1/10. ")
  assert string.contains(at_help(0, coach.Asked, False), "a question back")
  // Not in a concept session: no HELP line.
  assert !string.contains(turn(False, "x", "x"), "HELP:")
  // The system prompt says what the line means.
  assert string.contains(coach.system_prompt(), "HELP LEVEL:")
}

pub fn the_clarify_chat_offers_edge_cases_by_help_test() -> Nil {
  let asked = coach.Clarify("can it be empty?")
  assert string.contains(at_help(8, asked, True), "name the edge cases")
  assert !string.contains(at_help(8, asked, False), "edge cases")
  assert string.contains(at_help(3, asked, True), "volunteer nothing")
  assert !string.contains(at_help(5, asked, True), "edge cases")
}

pub fn silences_are_not_shown_and_old_replies_are_marked_test() -> Nil {
  let c = watching("a\nb", 0) |> coach.sent(coach.Idle, 0)
  let quiet = coach.answered(c, coach.Reply(coach.Silent, None, ""), 10)
  assert quiet.said == []
  assert coach.shown(quiet) == None
  // A reply that comes after four lines changed is about older code.
  let moved = coach.saw(c, "a\nw\nx\ny\nz", 5)
  let said = coach.answered(moved, coach.Reply(coach.Hint, Some(2), "h"), 10)
  let assert Some(shown) = coach.shown(said)
  assert shown.stale
  let fresh = coach.answered(c, coach.Reply(coach.Hint, Some(2), "h"), 10)
  let assert Some(shown) = coach.shown(fresh)
  assert !shown.stale
}

pub fn back_steps_through_what_was_said_test() -> Nil {
  let c =
    list.fold(["one", "two", "three"], watching("a", 0), fn(c, text) {
      coach.sent(c, coach.Asked, 0)
      |> coach.answered(coach.Reply(coach.Hint, None, text), 0)
    })
  let text = fn(c) {
    let assert Some(said) = coach.shown(c)
    said.reply.text
  }
  assert text(c) == "three"
  assert text(coach.step_back(c)) == "two"
  assert text(coach.step_back(coach.step_back(c))) == "one"
  // Round to the newest.
  assert text(c |> coach.step_back |> coach.step_back |> coach.step_back)
    == "three"
}

pub fn a_dead_process_is_restarted_a_few_times_test() -> Nil {
  let c = watching("a", 0) |> coach.sent(coach.Idle, 0)
  assert coach.timed_out(c, coach.timeout_ms + 1)
  assert !coach.timed_out(c, coach.timeout_ms - 1)
  let c = coach.failed(c, "gone", 1000)
  assert !coach.thinking(c)
  assert !c.primed
  assert !coach.should_start(c, 1000 + coach.restart_ms - 1)
  assert coach.should_start(c, 1000 + coach.restart_ms)
  let c = coach.failed(coach.failed(c, "gone", 1000), "gone", 1000)
  assert coach.given_up(c)
  assert !coach.should_start(c, 1_000_000)
}

// --- the memory page --------------------------------------------------------------

fn brief(memory: String) -> coach.Brief {
  coach.Brief(
    id: "binary-search",
    title: "Binary search",
    summary: "halve the range",
    step: 1,
    of: 3,
    record: "",
    memory:,
  )
}

fn concept_turn(first: Bool, memory: String) -> String {
  coach.turn_text(coach.Turn(
    reason: coach.Asked,
    first:,
    problem: kth(),
    code: "x",
    previous: "x",
    run: None,
    record: "",
    concept: Some(brief(memory)),
    help: Some(10),
    first_question: True,
    repeat: 0,
  ))
}

pub fn the_memory_page_goes_in_the_first_turn_only_test() -> Nil {
  let page = "# binary-search\n\n## My notes\n\nI mix up lo and hi.\n"
  let first = concept_turn(True, page)
  assert string.contains(
    first,
    "MEMORY PAGE (from the coach daemon; 'My notes' is the learner's own words):\n"
      <> page,
  )
  assert !string.contains(concept_turn(False, page), "MEMORY PAGE")
  assert !string.contains(concept_turn(True, ""), "MEMORY PAGE")
}

pub fn memory_pages_are_named_as_coachd_names_them_test() -> Nil {
  assert coach.memory_name("binary-search") == "binary-search"
  assert coach.memory_name("a/b\\c\u{0}d") == "a_b_c_d"
  assert coach.memory_name("") == "_"
  assert coach.memory_name(".") == "_."
  assert coach.memory_name("..") == "_.."
  assert coach.memory_name("...") == "..."
  assert string.ends_with(coach.memory_path("a/b"), "/gleamdrill/memory/a_b.md")
}

/// Question rows `from` to `to`, in order.
fn rows(from: Int, to: Int) -> String {
  case from > to {
    True -> ""
    False ->
      "| q"
      <> int.to_string(from)
      <> " | 5/10 | 0.50 | 2 | 1 | – |\n"
      <> rows(from + 1, to)
  }
}

/// A page as coachd writes it, with `count` questions and `notes` after.
fn page(count: Int, notes: String) -> String {
  "# binary-search\n\nScore **40%** · help **6** · 2 sessions · 9 questions\n\n"
  <> "## Last questions\n\nNewest first.\n\n"
  <> "| Question | Rating | e | Runs to pass | Asked hints | Follow-ups |\n"
  <> "|---|---|---|---|---|---|\n"
  <> rows(1, count)
  <> "\n## Notes from the judge\n\n- **q1**: keeps the bounds straight\n\n"
  <> notes
}

pub fn a_short_page_is_kept_whole_test() -> Nil {
  let p = page(3, "## My notes\n\nmine\n")
  assert coach.cap_memory(p, 6000) == p
}

pub fn a_long_page_loses_old_rows_first_and_keeps_my_notes_test() -> Nil {
  let notes = "## My notes\n\n" <> string.repeat("I forget lo <= hi. ", 40)
  let p = page(400, notes)
  assert string.length(p) > 6000
  let capped = coach.cap_memory(p, 6000)
  assert string.length(capped) <= 6000
  assert string.ends_with(capped, notes)
  // The newest rows, the score and the judge stay; the oldest go.
  assert string.contains(capped, "Score **40%**")
  assert string.contains(capped, "| q1 |")
  assert !string.contains(capped, "| q400 |")
  assert string.contains(capped, "keeps the bounds straight")
  assert string.contains(capped, "cut to fit")
}

pub fn notes_longer_than_the_cap_are_still_whole_test() -> Nil {
  let notes = "## My notes\n\n" <> string.repeat("x", 7000)
  assert coach.cap_memory(page(5, notes), 6000) == notes
  // With no table rows left to drop, the bottom of the rest goes.
  let capped = coach.cap_memory(page(0, "## My notes\n\nhi\n"), 120)
  assert string.length(capped) <= 120
  assert string.starts_with(capped, "# binary-search")
  assert string.ends_with(capped, "## My notes\n\nhi\n")
}

// --- the record -------------------------------------------------------------------

pub fn the_record_sums_up_test() -> Nil {
  assert coach.summarize([]) == ""
  let lines = [
    "{\"t\":1,\"ev\":\"turn\",\"reason\":\"idle\",\"hash\":\"x\",\"lines\":3}",
    "{\"t\":2,\"ev\":\"reply\",\"kind\":\"hint\",\"line\":2,\"text\":\"store next\",\"ms\":900}",
    "{\"t\":3,\"ev\":\"run\",\"passed\":1,\"total\":3,\"failed\":[\"empty list\",\"one node\"]}",
    "{\"t\":4,\"ev\":\"reply\",\"kind\":\"error\",\"line\":4,\"text\":\"off by one\",\"ms\":900}",
    "{\"t\":5,\"ev\":\"run\",\"passed\":3,\"total\":3,\"failed\":[]}",
    "not json",
  ]
  assert coach.summarize(lines)
    == "1 hints, 1 errors pointed out; 2 runs, 1 passed. failed before: empty list, one node. last said: \"off by one\"; \"store next\""
}

pub fn drills_are_named_for_files_test() -> Nil {
  assert coach.drill_id("Two pointers · kth node!", problem.TypeScript)
    == "two-pointers-kth-node.typescript"
}

pub fn nvim_writes_its_buffer_as_it_changes_test() -> Nil {
  let assert ["-c", autocmd] = coach.live_args("/usr/bin/nvim", "/tmp/x/.live")
  assert string.contains(autocmd, "TextChanged,TextChangedI")
  assert string.contains(autocmd, "writefile(getline(1,'$'), '/tmp/x/.live')")
  assert coach.live_args("vim -u NONE", "/f") != []
  assert coach.live_args("nano", "/f") == []
  assert coach.live_args("code -w", "/f") == []
}

// --- keys -------------------------------------------------------------------------

pub fn the_coach_s_keys_test() -> Nil {
  let code = keymap.DrillCode(has_check: True, revealed: False)
  assert keymap.resolve(code, prefix, "c") == Ok(keymap.CoachAsk)
  assert keymap.resolve(code, prefix, "m") == Ok(keymap.CoachMute)
  assert keymap.resolve(code, prefix, "h") == Ok(keymap.CoachMore)
  assert keymap.resolve(code, prefix, "H") == Ok(keymap.CoachBack)
  // With an editor in the pane, the prefix has them.
  assert keymap.resolve(keymap.DrillTerminal, prefix, "c") == Error(Nil)
  assert keymap.resolve(keymap.Prefixed, prefix, "c") == Ok(keymap.CoachAsk)
  assert keymap.resolve(keymap.Prefixed, prefix, "m") == Ok(keymap.CoachMute)
  assert keymap.resolve(keymap.Prefixed, prefix, "h") == Ok(keymap.CoachMore)
  assert keymap.resolve(keymap.Prefixed, prefix, "H") == Ok(keymap.CoachBack)
  // The border says so.
  assert list.any(keymap.hints(code, prefix, keymap.Border), fn(row) {
    row.label == "c" && row.hint == "coach"
  })
}

// --- a whole round trip, with a fake coach ------------------------------------------

fn fresh() -> app.Model {
  app.new(store.empty_guest(), False, prefix)
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

fn coach_messages() -> List(app.Msg) {
  runtime.take_posted()
  |> list.filter(fn(msg) {
    case msg {
      app.CoachReplied(..) | app.CoachExited(..) -> True
      _ -> False
    }
  })
}

fn deliver(m: app.Model) -> app.Model {
  list.fold(coach_messages(), m, fn(m, msg) { app.received(m, msg).0 })
}

/// A coach that logs what it is told and answers every turn with a hint
/// about line 2, fenced, as a model might.
fn fake_coach(dir: String) -> String {
  let script = dir <> "/fake.sh"
  let reply =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"```json\\n{\\\"kind\\\":\\\"hint\\\",\\\"line\\\":2,\\\"text\\\":\\\"store next first\\\"}\\n```\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  printf '%s\\n' \"$line\" >> '"
        <> dir
        <> "/told'\n  echo '{\"type\":\"system\",\"subtype\":\"init\"}'\n  echo '"
        <> reply
        <> "'\ndone\n",
    )
  "sh " <> script
}

pub fn a_fake_coach_answers_in_the_strip_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-fake-coach-")
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", fake_coach(dir))
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter"])
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let _ = coach_messages()
  let assert Some(s) = m.sitting
  assert app.coached(m, s)
  // The strip takes three rows from the code pane.
  let area = sys_area()
  assert app.layout(m, s, area).coach != None
  // Asked: the process starts and the turn goes.
  let m = press(m, ["c"])
  assert coach.thinking(m.coach)
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  assert !coach.thinking(m.coach)
  let assert Some(said) = coach.shown(m.coach)
  assert said.reply == coach.Reply(coach.Hint, Some(2), "store next first")
  // It was told the drill, and the record has the turn and the reply.
  let assert Ok(told) = sys.read_file(dir <> "/told")
  assert string.contains(told, "\"type\":\"user\"")
  assert string.contains(told, "DRILL: ")
  assert string.contains(told, "asked for a hint")
  let assert Some(id) = m.coach.drill
  let assert Ok(record) = sys.read_file(coach.record_path(id))
  assert string.contains(record, "\"ev\":\"turn\"")
  assert string.contains(record, "\"text\":\"store next first\"")
  // A run's result is told at once; muted, it isn't.
  let m = case m.sitting {
    Some(s) ->
      app.received(m, app.RunFinished(s.run_id, web.Ran(web.Cases([]), ""))).0
    None -> m
  }
  assert coach.thinking(m.coach)
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  let muted = press(m, ["m"])
  assert muted.coach.muted
  let muted = case muted.sitting {
    Some(s) -> app.received(muted, app.RunFinished(s.run_id, web.RunIdle)).0
    None -> muted
  }
  assert !coach.thinking(muted.coach)
  // Quitting stops it.
  let quit = press(m, ["ctrl+c"])
  assert quit.quit
  use _ <- promise.map(sleep(300))
  let _ = coach_messages()
  let assert Ok(told) = sys.read_file(dir <> "/told")
  assert string.contains(told, "the learner ran the tests")
  sys.remove_dir(dir)
}

pub fn a_coach_that_dies_is_marked_failed_test() -> Promise(Nil) {
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", "echo nope >&2; exit 3")
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter"])
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let m = press(m, ["c"])
  use _ <- promise.map(sleep(400))
  let m = deliver(m)
  assert !coach.thinking(m.coach)
  let assert coach.Failed(_, reason) = m.coach.process
  assert reason == "nope"
  // Its folder goes on quitting.
  let cwd = m.coach.cwd
  assert sys.exists(cwd)
  assert press(m, ["ctrl+c"]).quit
  assert !sys.exists(cwd)
}

pub fn off_there_is_no_strip_test() -> Nil {
  // The tests run with GLEAMDRILL_COACH=0.
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter"])
  let assert Some(s) = m.sitting
  assert coach.is_off(m.coach)
  assert !app.coached(m, s)
  assert app.layout(m, s, sys_area()).coach == None
  let asked = press(m, ["c"])
  assert option.map(asked.message, string.starts_with(_, "the coach is off"))
    == Some(True)
}

fn sys_area() -> geometry.Rect {
  geometry.rect_new(0, 0, 140, 39)
}

// --- the memory page, through a fake coach ---------------------------------------

/// A binary-search session, its chat skipped, with the fake coach on and
/// `text` (if any) as the concept's memory page; then the ask key twice.
/// The turns the coach was told, one JSON line each, and the model.
fn memory_turns(
  text: option.Option(String),
) -> Promise(#(List(String), app.Model)) {
  let dir = sys.temp_dir("gleamdrill-memory-")
  let file = coach.memory_path("binary-search")
  case text {
    Some(text) -> {
      let assert Ok(Nil) = sys.write_file(file, text)
      Nil
    }
    None -> sys.remove_file(file)
  }
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", fake_coach(dir))
  let m = app.open_guest(fresh(), "NeetCode 150")
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  let m = concepts_list.pick(m, "binary-search") |> press(["enter", "esc"])
  let m = press(m, ["c"])
  use _ <- promise.await(sleep(400))
  let m = deliver(m) |> press(["c"])
  use _ <- promise.await(sleep(400))
  let m = deliver(m)
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(200))
  let _ = runtime.take_posted()
  sys.remove_file(file)
  let told = case sys.read_file(dir <> "/told") {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
  sys.remove_dir(dir)
  #(told, m)
}

pub fn the_coach_reads_my_notes_on_the_first_turn_test() -> Promise(Nil) {
  let notes = "## My notes\n\nMEMO-7731: I always forget the lo <= hi bound.\n"
  use #(told, _) <- promise.map(memory_turns(Some(page(2, notes))))
  let assert [first, second] = told
  assert string.contains(first, "MEMORY PAGE (from the coach daemon")
  assert string.contains(
    first,
    "MEMO-7731: I always forget the lo <= hi bound.",
  )
  assert string.contains(first, "| q2 |")
  assert !string.contains(second, "MEMORY PAGE")
  assert !string.contains(second, "MEMO-7731")
}

pub fn no_page_no_block_test() -> Promise(Nil) {
  use #(told, _) <- promise.map(memory_turns(None))
  let assert [first, _] = told
  assert string.contains(first, "CONCEPT SESSION: ")
  assert !string.contains(first, "MEMORY PAGE")
}

pub fn a_huge_page_is_capped_with_my_notes_kept_test() -> Promise(Nil) {
  let notes = "## My notes\n\nMEMO-9902: off by one at the end.\n"
  use #(told, m) <- promise.map(memory_turns(Some(page(2000, notes))))
  let assert [first, ..] = told
  assert string.contains(first, "MEMO-9902: off by one at the end.")
  assert string.contains(first, "cut to fit")
  assert !string.contains(first, "| q2000 |")
  let assert Some(app.Sitting(concept: Some(session), ..)) = m.sitting
  assert string.length(session.memory) <= coach.memory_most
  assert string.ends_with(session.memory, notes)
}
