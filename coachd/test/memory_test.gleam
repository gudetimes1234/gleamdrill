import coachd/memory
import coachd/state
import coachd/understanding
import gleam/bit_array
import gleam/int
import gleam/option.{None, Some}
import gleam/string
import simplifile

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
  // Fresh every run: unique() starts again in every VM.
  let dir =
    "build/test-tmp/memory-"
    <> int.to_string(system_time())
    <> "-"
    <> int.to_string(unique())
  let _ = simplifile.delete_all([dir])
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

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int

@external(erlang, "os", "system_time")
fn system_time() -> Int
