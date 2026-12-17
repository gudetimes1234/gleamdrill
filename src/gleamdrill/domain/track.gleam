//// A track is a top-level category, and its *name* is its identity.
////
//// `ProblemRef(category, subcategory, title)` is what localStorage, the
//// server's `cards` table and the scheduler all agree on, and its `category`
//// already says which track a problem is in -- "NeetCode 150 (Go)",
//// "System Design". So no table needs a language column and no card has to
//// move: this module is a name for a mapping the data has always had, not a
//// new thing stored anywhere.
////
//// It exists so the forty-odd sites that want "which track is this" stop
//// reaching for `ref.category` and saying nothing about why. If tracks ever
//// stop being one-to-one with categories, `of_ref` and `all` are the two
//// functions that change.
////
//// One wart it papers over: Python's category is the bare "NeetCode 150"
//// (`neetcode_python.gleam`), where the other four carry a suffix. `label`
//// fixes that for display while the key never moves -- renaming it would
//// orphan every Python card in Postgres and in every browser, and the undo
//// snapshots in `reviews.card_before` embed the old string besides.

import gleam/list
import gleam/result
import gleam/string
import gleamdrill/content/problem.{type Category, type ProblemRef}
import gleamdrill/content/problems
import gleamdrill/content/problems/catalog
import wire

pub type Track =
  String

/// Every track in the catalogue, in catalogue order.
pub fn all() -> List(Track) {
  list.map(problems.all(), fn(category: Category) { category.name })
}

/// The whole mapping, in one line, named.
pub fn of_ref(ref: ProblemRef) -> Track {
  ref.category
}

/// Whether the catalogue still has this track. A stored name can outlive the
/// bundle that wrote it -- a renamed category, a stale offline cache -- and a
/// device preference pointing at nothing should fall back rather than empty
/// every screen.
pub fn exists(track: Track) -> Bool {
  list.contains(all(), track)
}

/// A track's name in a URL: lowercase letters and digits, with every run of
/// anything else one hyphen. "NeetCode 150 (Go)" is `neetcode-150-go`.
pub fn slug(track: Track) -> String {
  track
  |> string.lowercase
  |> string.to_graphemes
  |> list.fold(#([], False), fn(acc, char) {
    let #(kept, gap) = acc
    case string.contains("abcdefghijklmnopqrstuvwxyz0123456789", char) {
      True ->
        case gap, kept {
          True, [_, ..] -> #([char, "-", ..kept], False)
          _, _ -> #([char, ..kept], False)
        }
      False -> #(kept, True)
    }
  })
  |> fn(acc: #(List(String), Bool)) { acc.0 }
  |> list.reverse
  |> string.concat
}

/// The catalogue track a URL slug names.
pub fn from_slug(name: String) -> Result(Track, Nil) {
  list.find(all(), fn(track) { slug(track) == name })
}

/// What to call a track on screen: the language it drills, or the category's
/// own name where that already says what it is ("System Design").
pub fn label(track: Track) -> String {
  case find(track) {
    Ok(category) -> label_for(category)
    Error(Nil) -> track
  }
}

/// Two-letter tag, for the places every track can appear at once and a full
/// label would drown the titles.
pub fn tag(track: Track) -> String {
  case language(track) {
    Ok(problem.Python) ->
      case string.starts_with(track, catalog.name) {
        True -> "py"
        False -> "pr"
      }
    Ok(problem.Gleam) -> "gl"
    Ok(problem.TypeScript) ->
      case
        string.starts_with(track, catalog.name),
        string.starts_with(track, "TypeScript Fluency"),
        track == "Concepts"
      {
        True, _, _ -> "ts"
        _, True, _ -> "tf"
        _, _, True -> "cn"
        _, _, _ -> "am"
      }
    Ok(problem.Elixir) -> "ex"
    Ok(problem.Go) ->
      case string.starts_with(track, catalog.name) {
        True -> "go"
        False -> "gr"
      }
    Ok(problem.Haskell) -> "hs"
    Ok(problem.Ruby) ->
      case string.starts_with(track, catalog.name) {
        True -> "rb"
        False -> "rf"
      }
    Ok(problem.Board) -> "bd"
    Ok(problem.Concept) | Error(Nil) ->
      case exists(track) {
        True -> "sd"
        False -> "??"
      }
  }
}

/// Every track a user can stand on, in one fixed order: the catalogue's
/// first, because it is the curriculum's, then anything their standings hold
/// that the catalogue does not (a renamed category, a stale cache). The
/// switcher's rows, the status bar's window list and the prefix digits all
/// read this list, so a number can never disagree with the screen it names.
pub fn ordered(standings: List(wire.TrackStanding)) -> List(Track) {
  let known = list.map(standings, fn(s: wire.TrackStanding) { s.track })
  let extra = list.filter(known, fn(name) { !exists(name) })
  list.append(all(), extra)
}

/// Every track with its label, in catalogue order: the switcher's rows.
///
/// Derived from the content rather than a hardcoded list, so a new category
/// appears wherever tracks are offered without an edit here.
pub fn entries() -> List(#(Track, String)) {
  use category <- list.map(problems.all())
  #(category.name, label_for(category))
}

/// What a track drills, taken from its first problem. `Concept` and `Board`
/// are not programming languages; see `problem.Language`.
pub fn language(track: Track) -> Result(problem.Language, Nil) {
  use category <- result.try(find(track))
  use subcategory <- result.try(list.first(category.subcategories))
  use first <- result.try(list.first(subcategory.problems))
  Ok(first.language)
}

fn find(track: Track) -> Result(Category, Nil) {
  list.find(problems.all(), fn(category: Category) { category.name == track })
}

fn label_for(category: Category) -> String {
  case first_language(category) {
    // A concept or board category's name already says what it is ("System
    // Design", "System Design Board"); a language label would only repeat it.
    Ok(problem.Concept) | Ok(problem.Board) | Error(Nil) -> category.name
    // Only the NeetCode decks are told apart by language alone; any other
    // deck in a language ("Ruby Refactoring") is called by its own name.
    Ok(found) ->
      case string.starts_with(category.name, catalog.name) {
        True -> problem.language_label(found)
        False -> category.name
      }
  }
}

fn first_language(category: Category) -> Result(problem.Language, Nil) {
  use subcategory <- result.try(list.first(category.subcategories))
  use first <- result.try(list.first(subcategory.problems))
  Ok(first.language)
}
