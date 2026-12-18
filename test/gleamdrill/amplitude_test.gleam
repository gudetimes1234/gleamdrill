//// Amplitude Tech Screen: one group per reported question, in study order.
//// Catalogue order is the order the track is browsed in and the order "add
//// all" introduces drills, so these tests pin it.

import gleam/list
import gleam/string
import gleamdrill/content/problem
import gleamdrill/content/problems
import gleamdrill/content/problems/amplitude

pub fn groups_in_study_order_test() {
  let category = amplitude.category()
  assert list.map(category.subcategories, fn(s: problem.Subcategory) { s.name })
    == [
      "Dictionary encoding", "Counting events",
      "Dedupe, sort, group and sessions", "Linked lists", "Snake",
      "Employee tree", "Schema validator and stringify",
    ]
}

/// A drill whose stem has no files is dropped without a word by
/// `category`, so the count is what catches a stem left behind by a cut.
pub fn every_drill_builds_test() {
  let refs = problems.refs_in(amplitude.name)
  assert list.length(refs) == 45
}

pub fn browse_starts_on_dictionary_encoding_test() {
  let assert [first, second, ..] = problems.refs_in(amplitude.name)
  assert first.subcategory == "Dictionary encoding"
  assert first.title == "split(\",\") · the empty-input trap"
  assert second.title == "Map · word to index, first seen first"
}

/// Each group ends on the full question its warm-ups build up to.
pub fn each_group_ends_on_its_question_test() {
  let last_titles =
    amplitude.category().subcategories
    |> list.map(fn(s: problem.Subcategory) {
      let assert Ok(last) = list.last(s.problems)
      last.title
    })
  assert last_titles
    == [
      "Dictionary Encoding", "Events Per User", "Sessionize",
      "Swap Kth From End With Head", "Snake", "Employee Manager Cycle",
      "JSON.stringify",
    ]
}

/// Every prompt gives one worked example, so no prompt leaves the reader to
/// guess what a call returns.
pub fn every_prompt_has_an_example_test() {
  use s <- list.each(amplitude.category().subcategories)
  use drill <- list.each(s.problems)
  assert string.contains(drill.prompt, "<code>")
  assert string.contains(drill.prompt, "returns")
    || string.contains(drill.prompt, "gives")
    || string.contains(drill.prompt, " is <code>")
    || string.contains(drill.prompt, "become")
}
