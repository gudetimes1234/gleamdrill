//// The memory page, `memory/<concept>.md`: a short readable summary of a
//// concept that the daemon rewrites after every applied event. It is never the
//// source of truth (the waggle log is), except its `## My notes` section,
//// which belongs to the person and is kept byte for byte.

import coachd/event
import coachd/state.{type Recent, type State}
import gleam/bit_array
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import simplifile

/// The page's file for a concept. Characters that can't be in a file name
/// are replaced, so an id can never point outside the folder.
pub fn path(dir: String, concept: String) -> String {
  dir <> "/" <> file_name(concept) <> ".md"
}

fn file_name(concept: String) -> String {
  let name =
    concept
    |> string.replace("/", "_")
    |> string.replace("\\", "_")
    |> string.replace("\u{0}", "_")
  case name {
    "" | "." | ".." -> "_" <> name
    _ -> name
  }
}

/// The `## My notes` section of an existing page, from its heading to the
/// end of the file, byte for byte (it need not even be valid UTF-8). An empty
/// section if there is none.
@external(erlang, "coachd_ffi", "my_notes")
pub fn my_notes(existing: BitArray) -> BitArray

/// The whole page: the generated part, then `notes` (a `## My notes`
/// section from `my_notes`).
pub fn page(state: State, notes: BitArray) -> BitArray {
  bit_array.append(<<render(state):utf8>>, notes)
}

/// The generated part of the page, everything above `## My notes`.
pub fn render(state: State) -> String {
  let questions = case state.recent {
    [] -> "No questions yet.\n"
    recent ->
      "Newest first.\n\n"
      <> "| Question | Rating | e | Runs to pass | Asked hints | Follow-ups |\n"
      <> "|---|---|---|---|---|---|\n"
      <> string.concat(list.map(recent, row))
  }
  let judge = case list.take(state.judge_notes, 5) {
    [] -> "None yet.\n"
    notes ->
      list.map(notes, fn(n) {
        "- **"
        <> n.stem
        <> "**"
        <> approach(n.approach)
        <> ": "
        <> n.note
        <> "\n"
      })
      |> string.concat
  }
  "# "
  <> state.concept
  <> "\n\n"
  <> "Score **"
  <> percent(state.score)
  <> "** · help **"
  <> int.to_string(state.help)
  <> "** · "
  <> count(state.sessions, "session")
  <> " · "
  <> count(state.questions, "question")
  <> case state.in_session {
    True -> " · in a session"
    False -> ""
  }
  <> "\n\n"
  <> "<!-- Written by coachd from its event log after every event. Only the \"My notes\" section is yours: it is kept exactly as you write it. -->\n\n"
  <> "## Last questions\n\n"
  <> questions
  <> "\n## Notes from the judge\n\n"
  <> judge
  <> "\n"
}

fn row(r: Recent) -> String {
  let runs = case r.runs_to_pass {
    Some(n) -> int.to_string(n)
    None -> "didn't pass"
  }
  let followups = case r.followups {
    [] -> "–"
    fs ->
      list.map(fs, fn(f) { f.0 <> ": " <> event.outcome_to_string(f.1) })
      |> string.join(", ")
  }
  let stem = case r.skipped {
    True -> r.stem <> " (skipped)"
    False -> r.stem
  }
  "| "
  <> cell(stem)
  <> " | "
  <> int.to_string(r.rating)
  <> "/10 | "
  <> two_places(r.e)
  <> " | "
  <> runs
  <> " | "
  <> int.to_string(r.asked_hints)
  <> " | "
  <> cell(followups)
  <> " |\n"
}

fn approach(text: String) -> String {
  case text {
    "" -> ""
    _ -> " (" <> text <> ")"
  }
}

fn cell(text: String) -> String {
  string.replace(text, "|", "\\|")
}

fn percent(u: Float) -> String {
  int.to_string(float.round(u *. 100.0)) <> "%"
}

fn two_places(x: Float) -> String {
  let hundredths = float.round(x *. 100.0)
  let whole = int.to_string(hundredths / 100)
  let frac = int.to_string(hundredths % 100)
  whole <> "." <> string.pad_start(frac, 2, "0")
}

fn count(n: Int, word: String) -> String {
  int.to_string(n)
  <> " "
  <> word
  <> case n {
    1 -> ""
    _ -> "s"
  }
}

/// Rewrite the page for `state` in `dir`, keeping its `## My notes` section.
/// Written to a temporary file and renamed over the page, so a reader never
/// sees half a page.
pub fn write(dir: String, state: State) -> Result(Nil, simplifile.FileError) {
  let file = path(dir, state.concept)
  let existing = case simplifile.read_bits(file) {
    Ok(bits) -> bits
    Error(_) -> <<>>
  }
  let page = page(state, my_notes(existing))
  let temp = file <> ".tmp-" <> int.to_string(unique())
  case simplifile.create_directory_all(dir) {
    Error(e) -> Error(e)
    Ok(Nil) ->
      case simplifile.write_bits(temp, page) {
        Error(e) -> Error(e)
        Ok(Nil) ->
          case simplifile.rename(temp, file) {
            Ok(Nil) -> Ok(Nil)
            Error(e) -> {
              let _ = simplifile.delete(temp)
              Error(e)
            }
          }
      }
  }
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int
