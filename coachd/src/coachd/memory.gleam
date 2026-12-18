//// The memory page, `memory/<concept>.md`: a short readable summary of a
//// concept that the daemon rewrites after every applied event. It is never the
//// source of truth (the waggle log is), except its `## My notes` section,
//// which belongs to the person and is kept byte for byte.

import coachd/event
import coachd/state.{
  type CoachHint, type Failing, type Recent, type Repeat, type State,
}
import gleam/bit_array
import gleam/dict
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string
import simplifile

/// At most this many bullets under "Recurring mistakes".
pub const max_mistakes = 8

/// Of those, at most this many about the coach's words.
const max_hint_bullets = 3

/// And at most this many about issues the coach had to repeat.
const max_repeat_bullets = 3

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
  <> "\n## Recurring mistakes\n\n"
  <> case recurring(state) {
    [] -> "None yet.\n"
    bullets -> string.concat(bullets)
  }
  <> "\n## Notes from the judge\n\n"
  <> judge
  <> "\n"
}

// ------------------------------------------------------ recurring mistakes

/// The "Recurring mistakes" bullets, each a line (or two) ending in "\n":
/// issues the coach named again and again on one question (v1.4,
/// `coach_repeated`, newest first), failing case labels that failed in 2
/// or more questions or 3 or more runs, then what the coach kept saying, at
/// most `max_mistakes` in all. Deterministic: ties are broken by the text.
///
/// The coach's words are grouped by their gist: a reply that names a
/// failing case label goes with that label (the longest one it names), any
/// other by its first five words, lowercased, punctuation dropped. A group
/// recurs when it spans 2 or more questions or holds 3 or more replies. One
/// whose label has a bullet of its own adds the coach's newest words to that
/// bullet instead.
pub fn recurring(state: State) -> List(String) {
  let labels =
    dict.to_list(state.failing_cases)
    |> list.filter(fn(pair) {
      let #(_, f) = pair
      f.runs >= 3 || list.length(f.stems) >= 2
    })
    |> list.sort(fn(a, b) {
      let #(la, fa) = a
      let #(lb, fb) = b
      int.compare(list.length(fb.stems), list.length(fa.stems))
      |> order.break_tie(int.compare(fb.runs, fa.runs))
      |> order.break_tie(string.compare(la, lb))
    })
  let label_names = list.map(labels, fn(pair) { pair.0 })
  let groups =
    hint_groups(state.coach_hints, dict.keys(state.failing_cases))
    |> list.filter(fn(g) { list.length(g.stems) >= 2 || g.count >= 3 })
  // A group about a label that has a bullet joins that bullet.
  let #(joined, hints) =
    list.partition(groups, fn(g) {
      case g.label {
        Some(label) -> list.contains(label_names, label)
        None -> False
      }
    })
  let hints =
    list.sort(hints, fn(a, b) {
      int.compare(b.count, a.count)
      |> order.break_tie(int.compare(list.length(b.stems), list.length(a.stems)))
      |> order.break_tie(string.compare(a.key, b.key))
    })
    |> list.take(max_hint_bullets)
  let repeats =
    list.take(state.repeats, max_repeat_bullets) |> list.map(repeat_bullet)
  let label_bullets =
    labels
    |> list.take(max_mistakes - list.length(hints) - list.length(repeats))
    |> list.map(fn(pair) {
      let #(label, f) = pair
      let said =
        list.find(joined, fn(g) { g.label == Some(label) })
        |> fn(found) {
          case found {
            Ok(g) -> "  - The coach said: \"" <> g.newest <> "\"\n"
            Error(Nil) -> ""
          }
        }
      label_bullet(label, f) <> said
    })
  list.flatten([repeats, label_bullets, list.map(hints, hint_bullet)])
}

fn repeat_bullet(r: Repeat) -> String {
  "- **Told "
  <> times(r.times)
  <> " in a row** on "
  <> r.stem
  <> case r.line {
    Some(line) -> ", line " <> int.to_string(line)
    None -> ""
  }
  <> ": \""
  <> short(r.text)
  <> "\"\n"
}

fn label_bullet(label: String, f: Failing) -> String {
  "- **"
  <> short(label)
  <> "** failed in "
  <> count(f.runs, "run")
  <> ", "
  <> count(list.length(f.stems), "question")
  <> ": "
  <> stems(f.stems)
  <> "\n"
}

fn hint_bullet(g: HintGroup) -> String {
  "- The coach said this "
  <> times(g.count)
  <> " in "
  <> count(list.length(g.stems), "question")
  <> " ("
  <> stems(g.stems)
  <> "): \""
  <> g.newest
  <> "\"\n"
}

/// Up to three stems, then how many more.
fn stems(stems: List(String)) -> String {
  let shown = string.join(list.take(stems, 3), ", ")
  case list.length(stems) - 3 {
    more if more > 0 -> shown <> " +" <> int.to_string(more) <> " more"
    _ -> shown
  }
}

fn times(n: Int) -> String {
  case n {
    1 -> "once"
    2 -> "twice"
    _ -> int.to_string(n) <> " times"
  }
}

type HintGroup {
  HintGroup(
    key: String,
    /// The failing case label the replies name, if they name one.
    label: option.Option(String),
    count: Int,
    /// The questions, newest first, each once.
    stems: List(String),
    /// The newest reply's text, on one line and shortened.
    newest: String,
  )
}

/// The coach's words grouped by gist, `hints` newest first.
fn hint_groups(
  hints: List(CoachHint),
  labels: List(String),
) -> List(HintGroup) {
  // Longest label first, so "empty list" wins over "empty".
  let labels =
    labels
    |> list.filter(fn(l) { string.length(l) >= 3 })
    |> list.sort(fn(a, b) {
      int.compare(string.length(b), string.length(a))
      |> order.break_tie(string.compare(a, b))
    })
  let start: #(List(String), dict.Dict(String, HintGroup)) = #([], dict.new())
  hints
  |> list.fold(start, fn(acc, hint: CoachHint) {
    let #(keys, groups) = acc
    let lower = string.lowercase(hint.text)
    let label =
      list.find(labels, fn(l) { string.contains(lower, string.lowercase(l)) })
      |> option.from_result
    let key = case label {
      Some(l) -> "label:" <> l
      None -> "words:" <> gist(hint.text)
    }
    case key, dict.get(groups, key) {
      "words:", _ -> acc
      _, Ok(g) -> {
        let stems = case list.contains(g.stems, hint.stem) {
          True -> g.stems
          False -> list.append(g.stems, [hint.stem])
        }
        #(
          keys,
          dict.insert(groups, key, HintGroup(..g, count: g.count + 1, stems:)),
        )
      }
      _, Error(Nil) -> #(
        [key, ..keys],
        dict.insert(
          groups,
          key,
          HintGroup(
            key:,
            label:,
            count: 1,
            stems: [hint.stem],
            newest: short(hint.text),
          ),
        ),
      )
    }
  })
  |> fn(acc) {
    let #(keys, groups) = acc
    list.filter_map(list.reverse(keys), dict.get(groups, _))
  }
}

/// The first five words, lowercased, with punctuation dropped.
fn gist(text: String) -> String {
  text
  |> string.lowercase
  |> string.to_graphemes
  |> list.map(fn(g) {
    case is_word_char(g) {
      True -> g
      False -> " "
    }
  })
  |> string.concat
  |> string.split(" ")
  |> list.filter(fn(w) { w != "" })
  |> list.take(5)
  |> string.join(" ")
}

fn is_word_char(g: String) -> Bool {
  case g {
    "_" | "'" -> True
    _ ->
      case string.to_utf_codepoints(g) {
        [c] -> {
          let n = string.utf_codepoint_to_int(c)
          { n >= 48 && n <= 57 } || { n >= 97 && n <= 122 } || n > 127
        }
        _ -> True
      }
  }
}

/// On one line, at most 100 characters.
fn short(text: String) -> String {
  let line =
    text
    |> string.replace("\r", " ")
    |> string.replace("\n", " ")
    |> string.replace("\t", " ")
    |> string.split(" ")
    |> list.filter(fn(w) { w != "" })
    |> string.join(" ")
  case string.length(line) > 100 {
    True -> string.trim_end(string.slice(line, 0, 99)) <> "…"
    False -> line
  }
}

// ------------------------------------------------------------ questions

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
  replace(dir, file, page(state, my_notes(read(file))))
}

/// A file's bytes, or none if it can't be read.
pub fn read(file: String) -> BitArray {
  case simplifile.read_bits(file) {
    Ok(bits) -> bits
    Error(_) -> <<>>
  }
}

/// The `## My notes` section of a file, from its heading to the end, byte
/// for byte; `Error(Nil)` if it has none.
@external(erlang, "coachd_ffi", "find_my_notes")
pub fn find_my_notes(existing: BitArray) -> Result(BitArray, Nil)

/// Write `bits` to `file` in `dir` through a temporary file renamed over
/// it, so a reader never sees half a file.
pub fn replace(
  dir: String,
  file: String,
  bits: BitArray,
) -> Result(Nil, simplifile.FileError) {
  let temp = file <> ".tmp-" <> int.to_string(unique())
  case simplifile.create_directory_all(dir) {
    Error(e) -> Error(e)
    Ok(Nil) ->
      case simplifile.write_bits(temp, bits) {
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
