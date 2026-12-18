//// A concept file's optional `covers:` line: the catalogue groups whose
//// drills practise the concept, so a drill played on its own track (not as
//// a concept step) still counts towards the concept (tsk T382).
////
////     covers: Amplitude Tech Screen / Snake
////     covers: Amplitude Tech Screen / Dedupe, sort, group and sessions
////
//// Each entry is `track / group`. Several entries are separated by commas;
//// a comma starts a new entry only when what follows it has a `/`, so a
//// group's own commas stay in its name. `generate.gleam` reads the line
//// with `parse` and checks it with `check` against `tracks_in`; `parse`
//// and `check` are pure, for the tests.

import gleam/list
import gleam/result
import gleam/string
import simplifile

/// The entries of a `covers:` line's value, as `#(track, group)`, in order.
/// Error says what is wrong: an entry without a ` / `, an empty track or
/// group, or an entry listed twice.
pub fn parse(value: String) -> Result(List(#(String, String)), String) {
  let pieces = string.split(value, ",")
  // A piece with no `/` is the rest of the group before it.
  let entries =
    list.fold(pieces, [], fn(entries, piece) {
      case string.contains(piece, "/"), entries {
        False, [last, ..rest] -> [last <> "," <> piece, ..rest]
        _, _ -> [piece, ..entries]
      }
    })
    |> list.reverse
  use covers <- result.try(list.try_map(entries, entry))
  case covers {
    [] -> Error("`covers:` is empty")
    _ ->
      case list.length(list.unique(covers)) == list.length(covers) {
        True -> Ok(covers)
        False -> Error("`covers:` names a group twice")
      }
  }
}

fn entry(text: String) -> Result(#(String, String), String) {
  case string.split_once(text, "/") {
    Error(Nil) ->
      Error("`covers:` entries are `track / group`: " <> string.trim(text))
    Ok(#(track, group)) ->
      case string.trim(track), string.trim(group) {
        "", _ | _, "" ->
          Error(
            "`covers:` entry has an empty track or group: " <> string.trim(text),
          )
        track, group ->
          case string.contains(group, "/") {
            True -> Error("`covers:` entry has two `/`: " <> string.trim(text))
            False -> Ok(#(track, group))
          }
      }
  }
}

/// Checks a concept's covers against the catalogue's track modules, given
/// as `#(track name, module source)`: the track must be one of them, and its
/// module must name the group (as the string `"group"`). Error names the
/// first entry that isn't there.
pub fn check(
  covers: List(#(String, String)),
  tracks: List(#(String, String)),
) -> Result(Nil, String) {
  list.try_each(covers, fn(cover) {
    let #(track, group) = cover
    case list.key_find(tracks, track) {
      Error(Nil) -> Error("`covers:` names no such track: " <> track)
      Ok(source) ->
        case string.contains(source, "\"" <> group <> "\"") {
          True -> Ok(Nil)
          False ->
            Error("`covers:` names no such group in " <> track <> ": " <> group)
        }
    }
  })
}

/// The track a catalogue module defines: its `pub const name = "..."`.
pub fn track_name(source: String) -> Result(String, Nil) {
  use #(_, rest) <- result.try(string.split_once(source, "pub const name = \""))
  use #(name, _) <- result.map(string.split_once(rest, "\""))
  name
}

/// Every group covered by two concepts, as `#(track, group, first, second)`
/// with the concepts' ids: a group's drills count towards one concept.
pub fn clashes(
  concepts: List(#(String, List(#(String, String)))),
) -> List(#(String, String, String, String)) {
  let owned =
    list.flat_map(concepts, fn(concept) {
      list.map(concept.1, fn(cover) { #(cover, concept.0) })
    })
  list.index_map(owned, fn(pair, i) {
    list.drop(owned, i + 1)
    |> list.filter_map(fn(other) {
      case other.0 == pair.0 {
        True -> Ok(#(pair.0.0, pair.0.1, pair.1, other.1))
        False -> Error(Nil)
      }
    })
  })
  |> list.flatten
}

/// The catalogue's hand-written track modules in `dir`, as `#(track name,
/// source)`, for `check`. A module that defines no track is left out.
pub fn tracks_in(dir: String) -> List(#(String, String)) {
  let assert Ok(files) = simplifile.read_directory(dir)
  files
  |> list.filter(string.ends_with(_, ".gleam"))
  |> list.sort(string.compare)
  |> list.filter_map(fn(file) {
    use source <- result.try(
      simplifile.read(dir <> file) |> result.replace_error(Nil),
    )
    use name <- result.map(track_name(source))
    #(name, source)
  })
}
