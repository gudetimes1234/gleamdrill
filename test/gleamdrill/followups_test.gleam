//// Follow-ups (drills/followups): every one belongs to a TypeScript drill,
//// keeps that drill's cases, and adds its own.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/content/problems/generated/embedded_ts
import gleamdrill/content/problems/generated/followups.{
  Faster, FollowUp, NoExtraSpace, Recursion, TailRecursion,
}

pub fn all_test() {
  let all = followups.all()
  assert list.length(all) == 8
  assert list.map(all, fn(f) { #(f.stem, f.id, f.kind) })
    == [
      #("amp14_swap_kth_head", "constant-space", NoExtraSpace),
      #("amp15_events_per_user", "faster", Faster),
      #("cbs05_finish_min_rotated", "faster", Faster),
      #("cbs07_finish_koko", "faster", Faster),
      #("cll01_fix_reverse_list", "recursive", Recursion),
      #("cll01_fix_reverse_list", "tail", TailRecursion),
      #("cll02_finish_merge_lists", "recursive", Recursion),
      #("cll04_fix_cycle_check", "constant-space", NoExtraSpace),
    ]
}

pub fn for_stem_test() {
  let assert [recursive, tail] = followups.for_stem("cll01_fix_reverse_list")
  assert recursive.id == "recursive"
  assert recursive.needs == None
  assert tail.id == "tail"
  assert tail.needs == Some("recursive")
  assert string.contains(
    tail.ask,
    "Node doesn't optimise tail calls; this checks the shape.",
  )
  assert followups.for_stem("nc01_contains_duplicate") == []
}

pub fn kind_name_test() {
  assert followups.kind_name(TailRecursion) == "tail-recursion"
  assert followups.kind_name(NoExtraSpace) == "no-extra-space"
}

/// Each harness keeps every case row of its drill's own harness and adds at
/// least one follow-up case, written so the coach can read it.
pub fn every_harness_extends_its_drill_test() {
  use FollowUp(stem:, harness:, ask:, ..) <- list.each(followups.all())
  let assert Ok(embedded) = embedded_ts.by_stem(stem)
  assert ask != ""
  assert string.starts_with(
    harness,
    "import * as solution from \"./solution\";",
  )
  let rows = fn(text: String, prefix: String) {
    string.split(text, "\n")
    |> list.map(string.trim)
    |> list.filter(string.starts_with(_, prefix))
  }
  list.each(rows(embedded.check.harness, "[\""), fn(row) {
    assert list.contains(rows(harness, "[\""), row)
  })
  assert rows(harness, "[\"follow-up") != []
  list.each(rows(harness, "[\"follow-up"), fn(row) {
    assert string.contains(row, "\", show(")
    assert string.contains(row, "), attempt(() => ")
  })
}
