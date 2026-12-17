//// For the tests: the concepts list, by concept rather than by position,
//// so a new concept or group doesn't move a test onto another one.

import gleam/list
import gleam/option.{Some}
import gleamdrill_tui/app
import gleamdrill_tui/concept

/// Opens the concepts list (`c`) and puts its cursor on concept `id`: `s`
/// to its group, then `j` down to it. `↵` then starts it.
pub fn pick(m: app.Model, id: String) -> app.Model {
  let m = app.keypressed(m, "c").0
  let assert Ok(group) =
    list.find(concept.groups(), fn(g) {
      list.any(concept.in_group(g), fn(c) { c.id == id })
    })
  let m = to_group(m, group, list.length(concept.groups()))
  let assert Some(0) = m.concepts
  let assert Ok(at) =
    list.index_map(app.group_concepts(m), fn(c, i) { #(c.id, i) })
    |> list.key_find(id)
  list.fold(list.repeat("j", at), m, fn(m, key) { app.keypressed(m, key).0 })
}

fn to_group(m: app.Model, group: String, tries: Int) -> app.Model {
  case m.concept_group == group, tries {
    True, _ -> m
    False, 0 -> panic as { "no group " <> group }
    False, _ -> to_group(app.keypressed(m, "s").0, group, tries - 1)
  }
}
