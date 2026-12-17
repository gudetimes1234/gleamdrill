//// Concepts (drills/concepts): every step of every concept is playable from
//// the Concepts track, under its concept, with a starter to fix or finish.

import gleam/list
import gleam/option.{Some}
import gleamdrill/content/problem
import gleamdrill/content/problems
import gleamdrill/content/problems/concepts
import gleamdrill/content/problems/generated/concepts as concept_list

pub fn every_step_is_in_the_concepts_track_test() {
  let all = concept_list.all()
  assert list.length(all) >= 4
  use concept <- list.each(all)
  assert concept.track == concepts.name
  let found = problems.problems_in(concepts.name, concept.title)
  assert list.length(found) == list.length(concept.steps)
  use stem <- list.each(concept.steps)
  let assert Ok(ref) = concepts.ref_for(stem)
  assert ref.subcategory == concept.title
  let assert Ok(drill) = problems.find(ref.category, ref.subcategory, ref.title)
  let assert Some(check) = drill.check
  assert check.starter != ""
  assert drill.language == problem.TypeScript
  assert list.length(drill.solutions) >= 2
}

pub fn by_id_test() {
  let assert Ok(concept) = concept_list.by_id("binary-search")
  assert concept.title == "Binary search"
  assert concept_list.by_id("no-such-concept") == Error(Nil)
}

pub fn ref_for_unknown_stem_test() {
  assert concepts.ref_for("zz_not_a_step") == Error(Nil)
}

pub fn every_step_resolves_under_its_concept_test() {
  use concept <- list.each(concept_list.all())
  use stem <- list.each(concept.steps)
  let assert Ok(ref) = concepts.ref_for(stem)
  assert ref.category == concepts.name
  assert ref.subcategory == concept.title
}

pub fn groups_test() {
  assert concept_list.groups() == ["Concepts", "Amplitude Tech Screen"]
  use concept <- list.each(concept_list.all())
  assert concept.groups != []
  use group <- list.each(concept.groups)
  assert list.contains(concept_list.in_group(group), concept)
}

pub fn amplitude_group_test() {
  let ids =
    concept_list.in_group("Amplitude Tech Screen")
    |> list.map(fn(concept) { concept.id })
  assert ids
    == [
      "counting-events", "dedupe-sort-group", "dictionary-encoding",
      "linked-list-pointers", "recursion-over-values", "snake",
      "trees-and-cycles",
    ]
  let assert Ok(snake) = concept_list.by_id("snake")
  assert snake.groups == ["Amplitude Tech Screen", "Concepts"]
  let assert Ok(binary_search) = concept_list.by_id("binary-search")
  assert binary_search.groups == ["Concepts"]
  assert concept_list.in_group("No such group") == []
}

pub fn no_stem_in_two_concepts_test() {
  let stems = list.flat_map(concept_list.all(), fn(concept) { concept.steps })
  assert list.length(list.unique(stems)) == list.length(stems)
}
