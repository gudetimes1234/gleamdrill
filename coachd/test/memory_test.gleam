import coachd/memory
import coachd/state
import coachd/understanding
import gleam/bit_array
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import simplifile
import waggle/testing

pub fn my_notes_missing_gives_an_empty_section_test() {
  assert memory.my_notes(<<>>) == <<"## My notes\n">>
  assert memory.my_notes(<<"# x\n\nScore 4%\n">>) == <<"## My notes\n">>
}

pub fn my_notes_is_kept_byte_for_byte_test() {
  let notes = <<
    "## My notes\n\n- remember lo + (hi - lo) / 2  \r\n\tok\n\n\n":utf8,
  >>
  let page = bit_array.append(<<"# binary-search\n\nold stuff\n\n">>, notes)
  assert memory.my_notes(page) == notes
  // At the very start of the file too.
  assert memory.my_notes(notes) == notes
  // Not valid UTF-8: kept all the same.
  let odd = <<"## My notes\n":utf8, 255, 254, 0, "x":utf8>>
  assert memory.my_notes(bit_array.append(<<"# c\n">>, odd)) == odd
}

pub fn render_test() {
  let s =
    state.State(
      ..state.init("binary-search"),
      score: 0.66,
      help: 6,
      questions: 2,
      sessions: 1,
      recent: [
        state.Recent(
          stem: "cbs05",
          rating: 8,
          e: 0.898,
          runs_to_pass: Some(1),
          asked_hints: 0,
          followups: [#("log-n", understanding.Passed)],
          skipped: False,
        ),
        state.Recent(
          stem: "cbs04",
          rating: 3,
          e: 0.18,
          runs_to_pass: None,
          asked_hints: 2,
          followups: [],
          skipped: True,
        ),
      ],
      judge_notes: [state.JudgeNote("cbs05", "binary search", "Clean halves.")],
    )
  let page = memory.render(s)
  assert string.starts_with(page, "# binary-search\n")
  assert string.contains(
    page,
    "Score **66%** · help **6** · 1 session · 2 questions",
  )
  assert string.contains(
    page,
    "| cbs05 | 8/10 | 0.90 | 1 | 0 | log-n: passed |",
  )
  assert string.contains(
    page,
    "| cbs04 (skipped) | 3/10 | 0.18 | didn't pass | 2 | – |",
  )
  assert string.contains(page, "- **cbs05** (binary search): Clean halves.")
}

pub fn write_keeps_my_notes_test() {
  let dir = testing.temp_dir("memory")
  let s = state.init("linked-list")
  let assert Ok(Nil) = memory.write(dir, s)
  let file = memory.path(dir, "linked-list")
  let assert Ok(first) = simplifile.read(file)
  assert string.ends_with(first, "## My notes\n")

  // The person writes notes; the next rewrite keeps them exactly.
  let notes = <<"## My notes\n\nI mix up prev and next.\r\n  ":utf8, 200, 10>>
  let generated = string.drop_end(first, string.length("## My notes\n"))
  let assert Ok(Nil) =
    simplifile.write_bits(file, bit_array.append(<<generated:utf8>>, notes))
  let assert Ok(Nil) = memory.write(dir, state.State(..s, score: 0.5, help: 7))
  let assert Ok(bits) = simplifile.read_bits(file)
  assert memory.my_notes(bits) == notes
  let assert Ok(generated) =
    bit_array.slice(
      bits,
      0,
      bit_array.byte_size(bits) - bit_array.byte_size(notes),
    )
  let assert Ok(generated) = bit_array.to_string(generated)
  assert string.contains(generated, "Score **50%** · help **7**")
  // No temporary files left behind.
  assert simplifile.read_directory(dir) == Ok(["linked-list.md"])
}

pub fn path_stays_in_the_folder_test() {
  assert memory.path("m", "a/../b") == "m/a_.._b.md"
  assert memory.path("m", "..") == "m/_...md"
}

fn hint(stem: String, text: String) -> state.CoachHint {
  state.CoachHint(stem:, line: None, text:)
}

pub fn recurring_mistakes_none_yet_test() {
  let page = memory.render(state.init("graphs"))
  assert string.contains(
    page,
    "## Recurring mistakes\n\nNone yet.\n\n## Notes from the judge\n",
  )
  // One failing run, one coach reply: nothing recurs yet.
  let s =
    state.State(
      ..state.init("graphs"),
      failing_cases: dict.from_list([#("cycle", state.Failing(1, ["g01"]))]),
      coach_hints: [hint("g01", "Mark nodes as visited before you recurse.")],
    )
  assert memory.recurring(s) == []
}

pub fn recurring_mistakes_test() {
  let s =
    state.State(
      ..state.init("binary-search"),
      failing_cases: dict.from_list([
        // Two questions: recurs.
        #("empty list", state.Failing(2, ["cbs01", "cbs03"])),
        // Three runs of one question: recurs.
        #("one item", state.Failing(3, ["cbs02"])),
        // Two runs of one question: not yet.
        #("all equal", state.Failing(2, ["cbs04"])),
        // Five questions: first, with the stems cut at three.
        #("target missing", state.Failing(5, ["a", "b", "c", "d", "e"])),
      ]),
      // Newest first.
      coach_hints: [
        hint("cbs03", "With an EMPTY LIST, hi starts below lo.\nCheck it."),
        hint("cbs05", "Check   the loop's condition: lo < hi or lo <= hi?"),
        hint("cbs01", "What does your code do on an empty list?"),
        hint("cbs04", "check the loop's condition, lo <= hi"),
        hint("cbs02", "Nice."),
        hint("cbs02", "Nice."),
        hint("cbs02", "nice!"),
        hint("cbs01", "Try a smaller step."),
      ],
    )
  assert memory.recurring(s)
    == [
      "- **target missing** failed in 5 runs, 5 questions: a, b, c +2 more\n",
      "- **empty list** failed in 2 runs, 2 questions: cbs01, cbs03\n"
        <> "  - The coach said: \"With an EMPTY LIST, hi starts below lo. Check it.\"\n",
      "- **one item** failed in 3 runs, 1 question: cbs02\n",
      "- The coach said this 3 times in 1 question (cbs02): \"Nice.\"\n",
      "- The coach said this twice in 2 questions (cbs05, cbs04): \"Check the loop's condition: lo < hi or lo <= hi?\"\n",
    ]
  let page = memory.render(s)
  let assert Ok(#(_, after)) = string.split_once(page, "## Recurring mistakes")
  let assert Ok(#(section, _)) =
    string.split_once(after, "## Notes from the judge")
  assert string.starts_with(section, "\n\n- **target missing**")
  // Readable on a phone: no table in the section.
  assert !string.contains(section, "|")
}

pub fn recurring_mistakes_are_capped_test() {
  let labels =
    int.range(from: 1, to: 13, with: [], run: fn(acc, i) {
      [
        #(
          "case " <> int.to_string(i),
          state.Failing(3, ["q" <> int.to_string(i)]),
        ),
        ..acc
      ]
    })
  let hints =
    list.flat_map(["alpha", "beta", "gamma", "delta"], fn(word) {
      [hint("q1", word <> " again"), hint("q2", word <> " again")]
    })
  let s =
    state.State(
      ..state.init("c"),
      failing_cases: dict.from_list(labels),
      coach_hints: hints,
    )
  let bullets = memory.recurring(s)
  assert list.length(bullets) == memory.max_mistakes
  // Three about the coach's words, the rest labels, by name on a tie.
  let assert [first, ..] = bullets
  assert first == "- **case 1** failed in 3 runs, 1 question: q1\n"
  assert list.count(bullets, string.starts_with(_, "- The coach")) == 3
  // The same state gives the same bullets.
  assert memory.recurring(s) == bullets
}

pub fn long_coach_words_are_shortened_test() {
  let long = string.repeat("word ", 40)
  let s =
    state.State(..state.init("c"), coach_hints: [
      hint("a", long),
      hint("b", long),
    ])
  let assert [bullet] = memory.recurring(s)
  assert string.contains(bullet, "word word…\"\n")
  assert string.length(bullet) < 160
}

/// v1.4: an issue the coach had to name again and again comes first.
pub fn repeated_issues_are_recurring_mistakes_test() {
  let s =
    state.State(..state.init("dictionary-encoding"), repeats: [
      state.Repeat(
        "amp37_first_seen_map",
        Some(4),
        "Line 4: for...in walks the indexes; use for (const word of words).",
        3,
      ),
      state.Repeat("amp13_dictionary_encoding", None, "join with commas", 2),
    ])
  assert memory.recurring(s)
    == [
      "- **Told 3 times in a row** on amp37_first_seen_map, line 4: \"Line 4: for...in walks the indexes; use for (const word of words).\"\n",
      "- **Told twice in a row** on amp13_dictionary_encoding: \"join with commas\"\n",
    ]
  assert string.contains(memory.render(s), "**Told 3 times in a row**")
}
