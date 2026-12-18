//// A concept file's `covers:` line (`concept_covers`): how it reads, and
//// the checks `gleam run -m generate` makes of it.

import concept_covers
import gleam/list
import gleam/string
import simplifile

pub fn one_entry_test() {
  assert concept_covers.parse("Amplitude Tech Screen / Snake")
    == Ok([#("Amplitude Tech Screen", "Snake")])
}

pub fn several_entries_test() {
  assert concept_covers.parse(
      "Amplitude Tech Screen / Snake, Concepts / Linked list pointers",
    )
    == Ok([
      #("Amplitude Tech Screen", "Snake"),
      #("Concepts", "Linked list pointers"),
    ])
}

pub fn a_groups_own_commas_stay_test() {
  assert concept_covers.parse(
      "Amplitude Tech Screen / Dedupe, sort, group and sessions, Amplitude Tech Screen / Snake",
    )
    == Ok([
      #("Amplitude Tech Screen", "Dedupe, sort, group and sessions"),
      #("Amplitude Tech Screen", "Snake"),
    ])
}

pub fn malformed_entries_test() {
  let assert Error(no_slash) = concept_covers.parse("Snake")
  assert string.contains(no_slash, "track / group")
  let assert Error(empty) = concept_covers.parse("Amplitude Tech Screen / ")
  assert string.contains(empty, "empty")
  let assert Error(_) = concept_covers.parse(" / Snake")
  let assert Error(twice) =
    concept_covers.parse(
      "Amplitude Tech Screen / Snake, Amplitude Tech Screen / Snake",
    )
  assert string.contains(twice, "twice")
  let assert Error(_) = concept_covers.parse("a / b / c")
}

const tracks = [
  #("Amplitude Tech Screen", "    #(\"Snake\", [\n    #(\"Linked lists\", ["),
  #("Concepts", "pub const name = \"Concepts\""),
]

pub fn check_finds_the_track_and_group_test() {
  assert concept_covers.check([#("Amplitude Tech Screen", "Snake")], tracks)
    == Ok(Nil)
  assert concept_covers.check([], tracks) == Ok(Nil)
}

pub fn check_names_what_is_missing_test() {
  let assert Error(track) =
    concept_covers.check([#("Amplitude Screen", "Snake")], tracks)
  assert string.contains(track, "no such track: Amplitude Screen")
  let assert Error(group) =
    concept_covers.check([#("Amplitude Tech Screen", "Snakes")], tracks)
  assert string.contains(
    group,
    "no such group in Amplitude Tech Screen: Snakes",
  )
}

pub fn track_name_test() {
  assert concept_covers.track_name("x\npub const name = \"Concepts\"\n")
    == Ok("Concepts")
  assert concept_covers.track_name("no track here") == Error(Nil)
}

pub fn clashes_test() {
  let snake = #("Amplitude Tech Screen", "Snake")
  assert concept_covers.clashes([#("a", [snake]), #("b", [])]) == []
  assert concept_covers.clashes([#("a", [snake]), #("b", [snake])])
    == [#("Amplitude Tech Screen", "Snake", "a", "b")]
}

/// The real concept files: every `covers:` line reads and is in the real
/// catalogue, and the seven Amplitude groups are each covered once.
pub fn the_concept_files_cover_the_amplitude_groups_test() {
  let tracks = concept_covers.tracks_in("../src/gleamdrill/content/problems/")
  let assert Ok(files) = simplifile.read_directory("concepts")
  let covers =
    files
    |> list.filter(string.ends_with(_, ".txt"))
    |> list.flat_map(fn(file) {
      let assert Ok(text) = simplifile.read("concepts/" <> file)
      string.split(text, "\n")
      |> list.filter_map(fn(line) {
        case line {
          "covers:" <> value -> {
            let assert Ok(covers) = concept_covers.parse(value)
            assert concept_covers.check(covers, tracks) == Ok(Nil)
            Ok(#(string.drop_end(file, 4), covers))
          }
          _ -> Error(Nil)
        }
      })
    })
  assert concept_covers.clashes(covers) == []
  let amplitude =
    list.flat_map(covers, fn(c) {
      list.filter_map(c.1, fn(cover) {
        case cover.0 {
          "Amplitude Tech Screen" -> Ok(#(cover.1, c.0))
          _ -> Error(Nil)
        }
      })
    })
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  assert amplitude
    == [
      #("Counting events", "counting-events"),
      #("Dedupe, sort, group and sessions", "dedupe-sort-group"),
      #("Dictionary encoding", "dictionary-encoding"),
      #("Employee tree", "trees-and-cycles"),
      #("Linked lists", "linked-list-pointers"),
      #("Schema validator and stringify", "recursion-over-values"),
      #("Snake", "snake"),
    ]
}
