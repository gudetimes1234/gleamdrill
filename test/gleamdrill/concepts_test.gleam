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
