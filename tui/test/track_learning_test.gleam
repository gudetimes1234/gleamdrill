//// The coach learning from ordinary track drills (tsk T382): which concept
//// a track's drill counts towards, the events it sends the coach daemon
//// (with the fake daemon, `test/fake_coachd.mjs`), the coach's turns on it
//// (the concept's help level and memory page), one issue per reply, and
//// the REPEAT turn when the coach names the same issue again and again.

import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleamdrill/content/problems
import gleamdrill/content/problems/amplitude
import gleamdrill/model as web
import gleamdrill_tui/app
import gleamdrill_tui/coach
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
import gleamdrill_tui/runtime
import gleamdrill_tui/screen
import gleamdrill_tui/store
import gleamdrill_tui/sys
import wire.{type ProblemRef, ProblemRef}

const prefix = "ctrl+a"

/// The drill the user was on: amp37, a step of Dictionary encoding.
const map_drill = "Map · word to index, first seen first"

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

// --- which concept -----------------------------------------------------------------

fn amplitude_ref(stem: String) -> ProblemRef {
  let assert Ok(ref) =
    problems.refs_in(amplitude.name)
    |> list.find(fn(ref) { amplitude.stem_of(ref.title) == Ok(stem) })
  ref
}

pub fn a_drill_in_a_concepts_steps_counts_towards_it_test() -> Nil {
  let ref = amplitude_ref("amp36_split_empty")
  let assert Some(c) = concept.of_drill(ref)
  assert c.id == "dictionary-encoding"
  assert concept.stem_of_drill(ref) == "amp36_split_empty"
}

pub fn a_drill_in_a_covered_group_counts_towards_its_concept_test() -> Nil {
  // amp22 is in no concept's steps: Snake covers its group.
  let ref = amplitude_ref("amp22_point_key")
  assert ref.subcategory == "Snake"
  let assert Some(c) = concept.of_drill(ref)
  assert c.id == "snake"
  // The same for every Snake idiom drill, and every Amplitude group.
  list.each(problems.refs_in(amplitude.name), fn(ref) {
    assert option.is_some(concept.of_drill(ref))
  })
}

pub fn a_neetcode_drill_counts_towards_none_test() -> Nil {
  let ref = ProblemRef("NeetCode 150", "Arrays & Hashing", "Contains Duplicate")
  assert concept.of_drill(ref) == None
  assert concept.stem_of_drill(ref) == "Contains Duplicate"
}

pub fn a_concepts_track_step_played_alone_counts_too_test() -> Nil {
  let ref =
    ProblemRef(
      "Concepts",
      "Binary search",
      "Fix: binary search that never ends",
    )
  let assert Some(c) = concept.of_drill(ref)
  assert c.id == "binary-search"
  assert concept.stem_of_drill(ref) == "cbs01_fix_never_ends"
}

// --- one issue per reply -----------------------------------------------------------

pub fn a_second_issue_after_also_is_cut_test() -> Nil {
  assert coach.trim_also(
      "Line 4: for...in gives indexes. Also, the Map is never returned.",
    )
    == "Line 4: for...in gives indexes."
  assert coach.trim_also("Use for...of here! also check has().")
    == "Use for...of here!"
  assert coach.trim_also("Line 4 is wrong.\nAlso: line 6.")
    == "Line 4 is wrong."
  // "also" inside a sentence, or a word that starts with it, stays.
  assert coach.trim_also("This also skips words. Also-ran.")
    == "This also skips words. Also-ran."
  assert coach.trim_also("Already fine. Alsoknown.")
    == "Already fine. Alsoknown."
  // A reply that is only that sentence is kept whole.
  assert coach.trim_also("Also, line 4.") == "Also, line 4."
  assert coach.trim_also("") == ""
}

pub fn a_reply_is_read_with_its_also_cut_test() -> Nil {
  assert coach.parse_reply(
      "{\"kind\":\"error\",\"line\":4,\"text\":\"for...in walks indexes. Also, return the map.\"}",
    )
    == Ok(coach.Reply(coach.Mistake, Some(4), "for...in walks indexes."))
}

pub fn the_prompt_asks_for_one_issue_and_explains_repeat_test() -> Nil {
  let prompt = coach.system_prompt()
  assert string.contains(prompt, "Name ONLY the single most important problem")
  assert string.contains(prompt, "never \"Also, ...\"")
  assert string.contains(prompt, "REPEAT: a turn may say REPEAT")
  assert string.contains(prompt, "REPEAT overrides the HELP level")
}

// --- the same issue again ----------------------------------------------------------

fn error(line: Option(Int), text: String) -> coach.Reply {
  coach.Reply(coach.Mistake, line, text)
}

pub fn issues_are_the_same_by_line_and_key_words_test() -> Nil {
  let a =
    coach.issue_of(error(
      Some(4),
      "Line 4: `for...in` walks the array's indexes, not its words.",
    ))
  assert a.words == ["for...in", "walks", "array's", "indexes", "words"]
  let b =
    coach.issue_of(error(
      Some(4),
      "for...in gives you indexes as strings; you want for...of.",
    ))
  let other_line =
    coach.issue_of(error(Some(6), "for...in gives you indexes as strings."))
  let other_words = coach.issue_of(error(Some(4), "The Map is never returned."))
  assert coach.same_issue(a, b)
  assert !coach.same_issue(a, other_line)
  assert !coach.same_issue(a, other_words)
  // With no line, two key words in common.
  let c = coach.issue_of(error(None, "return the index Map at the end"))
  let d = coach.issue_of(error(None, "you never return the index Map"))
  let e = coach.issue_of(error(None, "return early"))
  assert coach.same_issue(c, d)
  assert !coach.same_issue(c, e)
}

pub fn the_count_goes_up_in_a_row_and_resets_test() -> Nil {
  let c = coach.blank(coach.NotStarted)
  let for_in = error(Some(4), "Line 4: for...in walks the indexes.")
  let c = coach.named(c, for_in)
  assert c.repeats == 1 && coach.repeated(c) == 0
  let c = coach.named(c, error(Some(4), "for...in again: indexes, not words."))
  assert coach.repeated(c) == 2
  // A silence or a talk answer leaves the count.
  let c = coach.named(c, coach.Reply(coach.Silent, None, ""))
  let c = coach.named(c, coach.Reply(coach.Answer, None, "Yes."))
  assert coach.repeated(c) == 2
  let c = coach.named(c, for_in)
  assert coach.repeated(c) == 3
  // Another issue starts over; "ok" clears it.
  let c = coach.named(c, error(Some(6), "Return the Map."))
  assert c.repeats == 1
  let c = coach.named(c, coach.Reply(coach.Fine, None, "passing"))
  assert c.repeats == 0 && c.issue == None
  // A new drill starts over too.
  let c = coach.named(coach.named(c, for_in), for_in)
  assert coach.repeated(c) == 2
  let fresh = coach.for_drill(c, "another.typescript", "", 0, None)
  assert fresh.repeats == 0 && fresh.issue == None
}

pub fn the_repeat_turn_says_repeat_test() -> Nil {
  let assert Ok(p) =
    problems.find(amplitude.name, "Dictionary encoding", map_drill)
  let turn = fn(reason, repeat) {
    coach.turn_text(coach.Turn(
      reason:,
      first: False,
      problem: p,
      code: "x",
      previous: "x",
      run: None,
      record: "",
      concept: None,
      help: Some(3),
      first_question: True,
      repeat:,
    ))
  }
  let text = turn(coach.AfterRun, 2)
  assert string.contains(
    text,
    "REPEAT: you have told them this 2 times; say it bluntly with the fix in one line of code.",
  )
  // After the HELP line, which it overrides.
  let assert Ok(#(before, _)) = string.split_once(text, "REPEAT:")
  assert string.contains(before, "HELP: 3/10")
  assert !string.contains(turn(coach.AfterRun, 0), "REPEAT")
  assert !string.contains(turn(coach.Talk("why?"), 3), "REPEAT")
}

pub fn the_strip_lights_up_for_two_seconds_test() -> Nil {
  let c = coach.blank(coach.NotStarted)
  assert !coach.flashing(c)
  let c = coach.flash(c, 1000)
  assert coach.flashing(c)
  assert coach.flashing(coach.fade(c, 1000 + coach.flash_ms - 1))
  assert !coach.flashing(coach.fade(c, 1000 + coach.flash_ms))
  assert coach.flash_ms == 2000
}

// --- a track drill with the fake daemon --------------------------------------------

fn deliver(m: app.Model) -> app.Model {
  list.fold(runtime.take_posted(), m, fn(m, msg) { app.received(m, msg).0 })
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

fn until(
  m: app.Model,
  done: fn(app.Model) -> Bool,
  next: fn(app.Model) -> Promise(a),
) -> Promise(a) {
  wait(m, done, 100, next)
}

fn wait(
  m: app.Model,
  done: fn(app.Model) -> Bool,
  tries: Int,
  next: fn(app.Model) -> Promise(a),
) -> Promise(a) {
  case done(m) || tries == 0 {
    True -> next(m)
    False -> {
      use _ <- promise.await(sleep(100))
      wait(app.update(deliver(m), 0).0, done, tries - 1, next)
    }
  }
}

/// A coach that writes down every turn it is told and answers each with
/// `reply` (a coach reply's JSON).
fn fake_coach(dir: String, reply: String) -> String {
  let script = dir <> "/coach.sh"
  // The reply as a JSON string inside claude's result line, inside a
  // single-quoted `echo` (so no `'` in it).
  let quoted =
    reply
    |> string.replace("\\", "\\\\")
    |> string.replace("\"", "\\\"")
    |> string.replace("'", "")
  let result =
    "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\""
    <> quoted
    <> "\"}"
  let assert Ok(Nil) =
    sys.write_file(
      script,
      "while IFS= read -r line; do\n  printf '%s\\n' \"$line\" >> '"
        <> dir
        <> "/coach-told'\n  echo '"
        <> result
        <> "'\ndone\n",
    )
  "sh " <> script
}

/// The Amplitude track open on the Map drill, with the fake daemon (every
/// concept at score .4, so help 6) and `coach_cmd` as the coach.
fn on_map_drill(dir: String, coach_cmd: String) -> app.Model {
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACH", "1")
  set_env("GLEAMDRILL_COACH_CMD", coach_cmd)
  set_env("GLEAMDRILL_COACHD", "1")
  set_env(
    "GLEAMDRILL_COACHD_CMD",
    "node test/fake_coachd.mjs " <> dir <> "/told",
  )
  set_env("FAKE_COACHD_SCORE", "0.4")
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), amplitude.name)
  let refs = app.browse_refs(m)
  let assert Ok(#(_, at)) =
    list.index_map(refs, fn(ref, i) { #(ref, i) })
    |> list.find(fn(pair) { { pair.0 }.title == map_drill })
  let m =
    app.Model(
      ..m,
      screen: screen.Browse,
      browse: app.Browse(cursor: at, filter: "", typing: False),
    )
    |> press(["enter"])
  set_env("GLEAMDRILL_COACH", "0")
  set_env("GLEAMDRILL_COACH_CMD", "exit 0")
  set_env("GLEAMDRILL_COACHD", "0")
  set_env("GLEAMDRILL_COACHD_CMD", "exit 0")
  set_env("FAKE_COACHD_SCORE", "")
  m
}

fn lines(file: String) -> List(String) {
  case sys.read_file(file) {
    Ok(text) -> string.split(text, "\n") |> list.filter(fn(l) { l != "" })
    Error(Nil) -> []
  }
}

/// The events the daemon was sent, by type.
fn sent(dir: String, kind: String) -> List(String) {
  lines(dir <> "/told")
  |> list.filter(fn(line) {
    string.contains(line, "\"op\":\"append\"")
    && string.contains(line, "\"type\":\"" <> kind <> "\"")
  })
}

fn announced(m: app.Model) -> Bool {
  case app.learning_of(m) {
    Some(learning) -> learning.announced
    None -> False
  }
}

fn answered(m: app.Model, turns: Int, dir: String) -> Bool {
  !coach.thinking(m.coach)
  && list.length(lines(dir <> "/coach-told")) == turns
  && list.length(m.coach.said) >= turns
}

/// `for (const word in words)`: the user's code, line 4 the loop.
const for_in =
  "// A Map from each distinct word to its index, in first-appearance order.
export function indexWords(words) {
  const index = new Map();
  for (const word in words) if (!index.has(word)) index.set(word, index.size);
  return index;
}
"

fn failing_run(m: app.Model) -> app.Model {
  let assert Some(s) = m.sitting
  let m =
    app.Model(
      ..m,
      sitting: Some(app.Sitting(..s, draft: for_in, run_id: s.run_id + 1)),
    )
  let run =
    web.Ran(
      web.Cases([
        web.CaseResult(
          label: "first seen first",
          expected: "Map(3) {\"USA\" => 0, \"Mexico\" => 1, \"Canada\" => 2}",
          actual: "Map(3) {\"0\" => 0, \"1\" => 1, \"2\" => 2}",
          passed: False,
        ),
      ]),
      "",
    )
  app.received(m, app.RunFinished(s.run_id + 1, run)).0
}

fn quit(m: app.Model, dir: String) -> Promise(Nil) {
  let _ = press(m, ["ctrl+c"])
  use _ <- promise.map(sleep(300))
  let _ = runtime.take_posted()
  sys.remove_dir(dir)
}

const memory_page =
  "# dictionary-encoding

## Recurring mistakes

- **Told 3 times in a row** on amp36_split_empty: \"split on an empty string gives one word\"
"

pub fn a_track_drill_reports_to_coachd_as_its_concept_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-track-learns-")
  let page = coach.memory_path("dictionary-encoding")
  let assert Ok(Nil) = sys.write_file(page, memory_page)
  let m =
    on_map_drill(
      dir,
      fake_coach(
        dir,
        "{\"kind\":\"hint\",\"line\":4,\"text\":\"Which loop gives the words themselves?\"}",
      ),
    )
  let assert Some(learning) = app.learning_of(m)
  assert learning.id == "dictionary-encoding"
  assert learning.stem == "amp37_first_seen_map"
  use m <- until(m, announced)
  // The concept's help level, from the daemon (score .4: help 6).
  let assert Some(learning) = app.learning_of(m)
  assert learning.help == Some(6)
  // `c`, then a failing run: each answered.
  let m = press(m, ["c"])
  use m <- until(m, answered(_, 1, dir))
  let m = failing_run(m)
  use m <- until(m, answered(_, 2, dir))
  let assert [first, after_run] = lines(dir <> "/coach-told")
  assert string.contains(first, "HELP: 6/10")
  assert string.contains(first, "CONCEPT: Dictionary encoding")
  assert string.contains(first, "MEMORY PAGE")
  assert string.contains(first, "split on an empty string gives one word")
  assert string.contains(after_run, "HELP: 6/10")
  assert !string.contains(after_run, "MEMORY PAGE")
  // Rated 7 with the 0-10 picker.
  let m = press(m, ["enter", "7"])
  use m <- until(m, fn(_) { sent(dir, "session_ended") != [] })
  let concept_events = fn(kind) {
    sent(dir, kind)
    |> list.filter(fn(line) {
      string.contains(line, "\"concept\":\"dictionary-encoding\"")
    })
  }
  let assert [started] = concept_events("session_started")
  assert string.contains(started, "\"session\":\"t")
  let assert [question] = concept_events("question_started")
  assert string.contains(question, "\"stem\":\"amp37_first_seen_map\"")
  assert string.contains(question, "\"help\":6")
  let assert [ran] = concept_events("ran")
  assert string.contains(ran, "\"passed\":false")
  assert string.contains(ran, "\"failing_cases\":[\"first seen first\"]")
  let hints = concept_events("hint")
  assert list.length(hints) == 2
  assert list.any(hints, string.contains(_, "\"asked\":true"))
  assert list.length(concept_events("coach_said")) == 2
  let assert [finished] = concept_events("question_finished")
  assert string.contains(finished, "\"rating\":7")
  assert string.contains(finished, "\"runs_total\":1")
  assert string.contains(finished, "\"asked_hints\":1")
  assert string.contains(finished, "\"peeked\":false")
  let assert [_] = concept_events("session_ended")
  // The concept's card was reviewed: the concepts list's due date moves.
  let assert Some(card) =
    concept.card_for(m.guest.concepts, "dictionary-encoding")
  assert card.reviews == 1
  assert app.learning_of(m) == None
  // And its score, as the daemon tells it.
  use m <- until(m, fn(m) {
    case app.concept_state(m, "dictionary-encoding") {
      Some(state) -> state.questions == 1
      None -> False
    }
  })
  let assert Some(state) = app.concept_state(m, "dictionary-encoding")
  assert state.score >. 0.4
  sys.remove_file(page)
  quit(m, dir)
}

pub fn a_skipped_track_drill_finishes_unrated_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-track-learns-")
  let m = on_map_drill(dir, "exit 0")
  use m <- until(m, announced)
  let m = press(m, ["n"])
  use m <- until(m, fn(_) { sent(dir, "question_finished") != [] })
  let assert [finished] = sent(dir, "question_finished")
  assert string.contains(finished, "\"rating\":null")
  assert string.contains(finished, "\"skipped\":true")
  assert sent(dir, "session_ended") == []
  assert concept.card_for(m.guest.concepts, "dictionary-encoding") == None
  quit(m, dir)
}

pub fn a_neetcode_drill_sends_nothing_test() -> Nil {
  let _ = runtime.take_posted()
  set_env("GLEAMDRILL_COACHD", "1")
  set_env("GLEAMDRILL_COACHD_CMD", "exit 0")
  let m =
    app.open_guest(app.new(store.empty_guest(), False, prefix), "NeetCode 150")
    |> press(["s"])
    |> press(["enter"])
  set_env("GLEAMDRILL_COACHD", "0")
  let assert Some(s) = m.sitting
  assert s.learning == None
  // Nothing woke the daemon.
  assert m.coachd.process == coachd.NotStarted
  let _ = runtime.take_posted()
  Nil
}

// --- the same issue, three times ---------------------------------------------------

pub fn the_third_turn_on_the_same_issue_says_repeat_test() -> Promise(Nil) {
  let dir = sys.temp_dir("gleamdrill-track-repeat-")
  let m =
    on_map_drill(
      dir,
      fake_coach(
        dir,
        "{\"kind\":\"error\",\"line\":4,\"text\":\"Line 4: for...in walks the indexes, not the words. Also, the Map needs returning.\"}",
      ),
    )
  use m <- until(m, announced)
  let m = failing_run(m)
  use m <- until(m, answered(_, 1, dir))
  // One issue per reply: the second sentence is cut.
  let assert Some(said) = coach.shown(m.coach)
  assert said.reply.text == "Line 4: for...in walks the indexes, not the words."
  // It is at the top of the output too (the view's test is the snapshot).
  let m = failing_run(m)
  use m <- until(m, answered(_, 2, dir))
  assert coach.repeated(m.coach) == 2
  let m = failing_run(m)
  use m <- until(m, answered(_, 3, dir))
  let assert [one, two, three] = lines(dir <> "/coach-told")
  assert !string.contains(one, "REPEAT")
  assert !string.contains(two, "REPEAT")
  assert string.contains(
    three,
    "REPEAT: you have told them this 2 times; say it bluntly with the fix in one line of code.",
  )
  // The daemon heard the repeats, for the memory page's recurring mistakes
  // (coachd's own tests take them from there to the page).
  let repeats = sent(dir, "coach_repeated")
  let assert [first_repeat, second_repeat] = repeats
  assert string.contains(first_repeat, "\"times\":2")
  assert string.contains(first_repeat, "\"line\":4")
  assert string.contains(first_repeat, "\"stem\":\"amp37_first_seen_map\"")
  assert string.contains(second_repeat, "\"times\":3")
  quit(m, dir)
}
