//// Concept sessions (docs/prd/coach.md, milestone 2): one FSRS card per
//// concept, scheduled in lengths that suit a session of a few steps (30
//// minutes, 2 hours, then a day or two), the steps a session serves, chosen
//// from the record, and the concept's own record.
////
//// The cards and the scheduler's settings live in the guest file
//// (`store.gleam`), under a `concepts` key the web app's import ignores.
//// The record is the coach's: `coach/<id>.concept.jsonl` holds a session's
//// steps and its rating, and every coach event of a step's drill carries
//// the concept's id.

import fsrs
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import gleamdrill/content/problems/amplitude
import gleamdrill/content/problems/concepts as concept_track
import gleamdrill/content/problems/generated/concepts as catalogue
import gleamdrill_tui/coach
import wire.{type ProblemRef}

// --- the cards and their settings --------------------------------------------------

/// How concepts are scheduled, and when the check for understanding comes.
pub type Settings {
  Settings(
    /// Minutes: a new concept comes back after the first, then the second.
    learning_steps: List(Int),
    /// Minutes: a concept forgotten comes back after these.
    relearning_steps: List(Int),
    /// Days: never further out than this.
    maximum_days: Int,
    /// The chat before the code, in concept sessions.
    chat_concepts: Bool,
    /// The chat before the code, on every other drill.
    chat_drills: Bool,
  )
}

/// The steps and the cap are every track's (`wire.default_scheduler`).
pub fn default_settings() -> Settings {
  Settings(
    learning_steps: wire.learning_steps,
    relearning_steps: wire.relearning_steps,
    maximum_days: wire.maximum_days,
    chat_concepts: True,
    chat_drills: False,
  )
}

/// One concept's card: its FSRS state, the last rating, how many ratings.
pub type Card {
  Card(
    id: String,
    card: fsrs.Card,
    last_rating: Option(fsrs.Rating),
    reviews: Int,
  )
}

pub type Store {
  Store(settings: Settings, cards: List(Card))
}

pub fn empty() -> Store {
  Store(default_settings(), [])
}

/// The FSRS config concepts are scheduled with: every track's
/// (`wire.default_scheduler`, no fuzz), with the concept's steps and cap.
pub fn scheduler(s: Settings) -> fsrs.Config {
  fsrs.Config(
    ..wire.default_scheduler(),
    learning_steps: s.learning_steps,
    relearning_steps: s.relearning_steps,
    maximum_interval: int.max(1, s.maximum_days),
    enable_fuzz: False,
  )
}

pub fn card_for(store: Store, id: String) -> Option(Card) {
  list.find(store.cards, fn(c) { c.id == id }) |> option.from_result
}

/// The concept's card after `rating` at `now`, and the store with it.
pub fn review(
  store: Store,
  id: String,
  rating: fsrs.Rating,
  now: Timestamp,
) -> #(Store, Card) {
  let before = case card_for(store, id) {
    Some(c) -> c
    None -> Card(id, fsrs.new_card(now), None, 0)
  }
  let after =
    Card(
      id:,
      card: fsrs.review(
        before.card,
        rating,
        now,
        scheduler(store.settings),
        0.0,
      ),
      last_rating: Some(rating),
      reviews: before.reviews + 1,
    )
  let others = list.filter(store.cards, fn(c) { c.id != id })
  #(Store(..store, cards: [after, ..others]), after)
}

/// Seconds until the concept would be due after `rating` now: for the
/// rating question's hints.
pub fn preview(
  store: Store,
  id: String,
  rating: fsrs.Rating,
  now: Timestamp,
) -> Int {
  let #(_, card) = review(store, id, rating, now)
  fsrs.interval_seconds(card.card, now)
}

/// When a concept is due, in a learner's words: "now", "in 30m", "in 2h",
/// "in 1h 15m", "tomorrow", "in 2d".
pub fn due_text(seconds: Int) -> String {
  let minutes = { seconds + 59 } / 60
  case seconds {
    _ if seconds <= 0 -> "now"
    _ if minutes < 60 -> "in " <> int.to_string(minutes) <> "m"
    _ if seconds < 86_400 ->
      "in "
      <> int.to_string(minutes / 60)
      <> "h"
      <> case minutes % 60 {
        0 -> ""
        m -> " " <> int.to_string(m) <> "m"
      }
    _ if seconds < 2 * 86_400 -> "tomorrow"
    _ -> "in " <> int.to_string(seconds / 86_400) <> "d"
  }
}

/// "30m, 2h": a list of minutes as the settings show them.
pub fn minutes_text(minutes: List(Int)) -> String {
  case minutes {
    [] -> "none"
    _ ->
      list.map(minutes, fn(m) {
        case m >= 60 && m % 60 == 0 {
          True -> int.to_string(m / 60) <> "h"
          False -> int.to_string(m) <> "m"
        }
      })
      |> string.join(", ")
  }
}

pub fn rating_name(rating: fsrs.Rating) -> String {
  case rating {
    fsrs.Again -> "again"
    fsrs.Hard -> "hard"
    fsrs.Good -> "good"
    fsrs.Easy -> "easy"
  }
}

// --- the catalogue ------------------------------------------------------------------

/// Every concept, in id order.
pub fn all() -> List(catalogue.Concept) {
  catalogue.all()
}

pub fn find(id: String) -> Result(catalogue.Concept, Nil) {
  list.find(catalogue.all(), fn(c) { c.id == id })
}

/// The concept a drill counts towards when it is played on its own track
/// (tsk T382): the concept whose steps list the drill's stem, or else the
/// one that `covers` the drill's track and group. None for a drill of no
/// concept (NeetCode and the rest), which the coach treats as it always
/// has.
pub fn of_drill(ref: ProblemRef) -> Option(catalogue.Concept) {
  let by_step = case drill_stem(ref) {
    Ok(stem) ->
      list.find(catalogue.all(), fn(c) { list.contains(c.steps, stem) })
    Error(Nil) -> Error(Nil)
  }
  result.lazy_or(by_step, fn() {
    catalogue.covering(ref.category, ref.subcategory)
  })
  |> option.from_result
}

/// The stem of a drill played on its own track, for the coach daemon's
/// events: its drill stem where it has one (the Amplitude and Concepts
/// tracks), else its title.
pub fn stem_of_drill(ref: ProblemRef) -> String {
  drill_stem(ref) |> result.unwrap(ref.title)
}

fn drill_stem(ref: ProblemRef) -> Result(String, Nil) {
  case ref.category {
    track if track == amplitude.name -> amplitude.stem_of(ref.title)
    track if track == concept_track.name ->
      concept_track.stem_of(ref.subcategory, ref.title)
    _ -> Error(Nil)
  }
}

// --- the groups ---------------------------------------------------------------------

/// The concepts list's groups, in the order shown: these first, then any
/// other group the catalogue has, as it first names them.
const group_order = ["Amplitude Tech Screen", "Concepts"]

/// Within a group, easiest first; a concept not named here comes after
/// these, in id order.
fn easiest_first(group: String) -> List(String) {
  case group {
    "Amplitude Tech Screen" -> [
      "dictionary-encoding", "counting-events", "dedupe-sort-group",
      "linked-list-pointers", "snake", "trees-and-cycles",
      "recursion-over-values",
    ]
    "Concepts" -> ["linked-list-pointers", "binary-search", "tree-traversal"]
    _ -> []
  }
}

/// A concept's groups: "Concepts" for one that names none.
fn groups_of(c: catalogue.Concept) -> List(String) {
  case c.groups {
    [] -> ["Concepts"]
    groups -> groups
  }
}

/// Every group with a concept in it, in the order the list shows them.
pub fn groups() -> List(String) {
  let named = list.flat_map(all(), groups_of) |> list.unique
  list.append(
    list.filter(group_order, list.contains(named, _)),
    list.filter(named, fn(g) { !list.contains(group_order, g) }),
  )
}

/// A group's concepts, easiest first. A concept in two groups is in both
/// lists, the same concept (its card and score are keyed by its id).
pub fn in_group(group: String) -> List(catalogue.Concept) {
  let named = easiest_first(group)
  let rank = fn(c: catalogue.Concept) {
    list.index_map(named, fn(id, i) { #(id, i) })
    |> list.key_find(c.id)
    |> result.unwrap(list.length(named))
  }
  all()
  |> list.filter(fn(c) { list.contains(groups_of(c), group) })
  |> list.sort(fn(a, b) {
    int.compare(rank(a), rank(b))
    |> order.break_tie(string.compare(a.id, b.id))
  })
}

/// The group after `group`, round to the first.
pub fn next_group(group: String) -> String {
  let all_groups = groups()
  case list.drop_while(all_groups, fn(g) { g != group }) {
    [_, next, ..] -> next
    _ -> list.first(all_groups) |> result.unwrap(group)
  }
}

// --- the guest file's `concepts` --------------------------------------------------

/// The format of the `concepts` block, for a later change to read old files.
pub const version = 1

pub fn to_json(store: Store) -> Json {
  let s = store.settings
  json.object([
    #("version", json.int(version)),
    #(
      "settings",
      json.object([
        #("learningSteps", json.array(s.learning_steps, json.int)),
        #("relearningSteps", json.array(s.relearning_steps, json.int)),
        #("maximumDays", json.int(s.maximum_days)),
        #("chatConcepts", json.bool(s.chat_concepts)),
        #("chatDrills", json.bool(s.chat_drills)),
      ]),
    ),
    #("cards", json.array(store.cards, card_to_json)),
  ])
}

fn card_to_json(c: Card) -> Json {
  let #(state, step) = case c.card.state {
    fsrs.Learning(step) -> #("learning", step)
    fsrs.Review -> #("review", 0)
    fsrs.Relearning(step) -> #("relearning", step)
  }
  json.object([
    #("id", json.string(c.id)),
    #("state", json.string(state)),
    #("step", json.int(step)),
    #(
      "stability",
      json.nullable(
        option.map(c.card.memory, fn(m) { m.stability }),
        json.float,
      ),
    ),
    #(
      "difficulty",
      json.nullable(
        option.map(c.card.memory, fn(m) { m.difficulty }),
        json.float,
      ),
    ),
    #("due", json.float(fsrs.to_epoch(c.card.due))),
    #(
      "lastReview",
      json.nullable(option.map(c.card.last_review, fsrs.to_epoch), json.float),
    ),
    #(
      "lastRating",
      json.nullable(option.map(c.last_rating, fsrs.rating_to_int), json.int),
    ),
    #("reviews", json.int(c.reviews)),
  ])
}

/// Every field optional, so a block from an older version (or one written
/// by hand) reads, with the defaults for what it lacks.
pub fn decoder() -> Decoder(Store) {
  let d = default_settings()
  let settings = {
    use learning_steps <- decode.optional_field(
      "learningSteps",
      d.learning_steps,
      decode.list(decode.int),
    )
    use relearning_steps <- decode.optional_field(
      "relearningSteps",
      d.relearning_steps,
      decode.list(decode.int),
    )
    use maximum_days <- decode.optional_field(
      "maximumDays",
      d.maximum_days,
      decode.int,
    )
    use chat_concepts <- decode.optional_field(
      "chatConcepts",
      d.chat_concepts,
      decode.bool,
    )
    use chat_drills <- decode.optional_field(
      "chatDrills",
      d.chat_drills,
      decode.bool,
    )
    decode.success(Settings(
      learning_steps:,
      relearning_steps:,
      maximum_days:,
      chat_concepts:,
      chat_drills:,
    ))
  }
  use settings <- decode.optional_field("settings", d, settings)
  use cards <- decode.optional_field("cards", [], decode.list(card_decoder()))
  decode.success(Store(settings:, cards:))
}

fn number() -> Decoder(Float) {
  decode.one_of(decode.float, [decode.int |> decode.map(int.to_float)])
}

fn card_decoder() -> Decoder(Card) {
  use id <- decode.field("id", decode.string)
  use state <- decode.optional_field("state", "learning", decode.string)
  use step <- decode.optional_field("step", 0, decode.int)
  use stability <- decode.optional_field(
    "stability",
    None,
    decode.optional(number()),
  )
  use difficulty <- decode.optional_field(
    "difficulty",
    None,
    decode.optional(number()),
  )
  use due <- decode.field("due", number())
  use last_review <- decode.optional_field(
    "lastReview",
    None,
    decode.optional(number()),
  )
  use last_rating <- decode.optional_field(
    "lastRating",
    None,
    decode.optional(decode.int),
  )
  use reviews <- decode.optional_field("reviews", 0, decode.int)
  let state = case state {
    "review" -> fsrs.Review
    "relearning" -> fsrs.Relearning(step)
    _ -> fsrs.Learning(step)
  }
  let memory = case stability, difficulty {
    Some(s), Some(d) -> Some(fsrs.Memory(s, d))
    _, _ -> None
  }
  decode.success(Card(
    id:,
    card: fsrs.Card(
      state:,
      memory:,
      due: fsrs.from_epoch(due),
      last_review: option.map(last_review, fsrs.from_epoch),
    ),
    last_rating: option.then(last_rating, fn(n) {
      fsrs.rating_from_int(n) |> option.from_result
    }),
    reviews:,
  ))
}

// --- the record ---------------------------------------------------------------------

/// The concept's record in the coach's folder: `<id>.concept.jsonl`.
pub fn record_id(id: String) -> String {
  id <> ".concept"
}

/// How one step went in one session.
pub type StepEvent {
  StepEvent(
    /// The session's start, in ms: the steps of one session share it.
    session: Int,
    step: String,
    passed: Bool,
    /// Passed with no hint from the coach and no solution shown.
    clean: Bool,
  )
}

fn step_event_decoder() -> Decoder(Result(StepEvent, Nil)) {
  use ev <- decode.field("ev", decode.string)
  case ev {
    "step" -> {
      use session <- decode.field("session", decode.int)
      use step <- decode.field("step", decode.string)
      use passed <- decode.optional_field("passed", False, decode.bool)
      use hints <- decode.optional_field("hints", 0, decode.int)
      use peeked <- decode.optional_field("peeked", False, decode.bool)
      decode.success(
        Ok(StepEvent(
          session:,
          step:,
          passed:,
          clean: passed && hints == 0 && !peeked,
        )),
      )
    }
    _ -> decode.success(Error(Nil))
  }
}

/// The steps the record has, oldest first. Lines that don't read are left out.
pub fn history(lines: List(String)) -> List(StepEvent) {
  list.filter_map(lines, fn(line) {
    json.parse(line, step_event_decoder())
    |> result.replace_error(Nil)
    |> result.flatten
  })
}

/// The steps a session serves, in the concept's order: three, or four when
/// four or more of them are failing or unseen.
///
/// Chosen weakest first: a step whose last try failed, then one never
/// served, then one passed with help (a hint, a solution shown), then one
/// passed cleanly; fewer tries first within each, the concept's order last.
/// A step passed cleanly in the last session is left out, unless there are
/// too few others to make three.
pub fn pick(steps: List(String), history: List(StepEvent)) -> List(String) {
  let last_session =
    list.fold(history, -1, fn(latest, e) { int.max(latest, e.session) })
  let rank = fn(step: String) {
    let tries = list.filter(history, fn(e) { e.step == step })
    let weakness = case list.last(tries) {
      Error(Nil) -> 1
      Ok(StepEvent(passed: False, ..)) -> 0
      Ok(StepEvent(clean: False, ..)) -> 2
      Ok(_) -> 3
    }
    #(weakness, list.length(tries))
  }
  let ranked =
    list.index_map(steps, fn(step, i) { #(step, rank(step), i) })
    |> list.sort(fn(a, b) {
      let #(_, #(wa, ta), ia) = a
      let #(_, #(wb, tb), ib) = b
      int.compare(wa, wb)
      |> order.break_tie(int.compare(ta, tb))
      |> order.break_tie(int.compare(ia, ib))
    })
  let clean_last = fn(step: String) {
    list.any(history, fn(e) {
      e.session == last_session && e.step == step && e.clean
    })
  }
  let #(rested, open) = list.partition(ranked, fn(r) { clean_last(r.0) })
  let weak = list.count(open, fn(r) { r.1.0 <= 1 })
  let size = case weak >= 4 {
    True -> 4
    False -> 3
  }
  let chosen =
    list.append(list.take(open, size), list.take(rested, size))
    |> list.take(size)
  chosen
  |> list.sort(fn(a, b) { int.compare(a.2, b.2) })
  |> list.map(fn(r) { r.0 })
}

type Event {
  StepDone(title: String, passed: Bool, hints: Int, peeked: Bool)
  Session(rating: String)
  Other
}

fn event_decoder() -> Decoder(Event) {
  use ev <- decode.field("ev", decode.string)
  case ev {
    "step" -> {
      use title <- decode.optional_field("title", "", decode.string)
      use step <- decode.optional_field("step", "", decode.string)
      use passed <- decode.optional_field("passed", False, decode.bool)
      use hints <- decode.optional_field("hints", 0, decode.int)
      use peeked <- decode.optional_field("peeked", False, decode.bool)
      decode.success(StepDone(
        case title {
          "" -> step
          _ -> title
        },
        passed,
        hints,
        peeked,
      ))
    }
    "session" -> {
      use rating <- decode.optional_field("rating", "", decode.string)
      decode.success(Session(rating))
    }
    _ -> decode.success(Other)
  }
}

/// The concept's record in a line for the coach: how many sessions and how
/// they were rated, which steps weren't passed, and how much help it took.
/// "" for a concept with no record.
pub fn summarize(lines: List(String)) -> String {
  let events =
    list.filter_map(lines, fn(line) {
      json.parse(line, event_decoder()) |> result.replace_error(Nil)
    })
  let ratings =
    list.filter_map(events, fn(e) {
      case e {
        Session(rating) if rating != "" -> Ok(rating)
        _ -> Error(Nil)
      }
    })
  // title, passed, hints, peeked
  let steps =
    list.filter_map(events, fn(e) {
      case e {
        StepDone(title:, passed:, hints:, peeked:) ->
          Ok(#(title, passed, hints, peeked))
        _ -> Error(Nil)
      }
    })
  case ratings, steps {
    [], [] -> ""
    _, _ -> {
      let failing =
        list.filter(steps, fn(e) { !e.1 })
        |> list.map(fn(e) { e.0 })
        |> list.unique
        |> list.take(3)
      let hints = list.fold(steps, 0, fn(n, e) { n + e.2 })
      [
        Some(
          int.to_string(list.length(ratings))
          <> " sessions rated ("
          <> case list.reverse(ratings) |> list.take(3) {
            [] -> "none yet"
            recent -> "latest first: " <> string.join(recent, ", ")
          }
          <> "); "
          <> int.to_string(list.length(steps))
          <> " steps played, "
          <> int.to_string(list.count(steps, fn(e) { e.1 }))
          <> " passed, "
          <> int.to_string(hints)
          <> " hints, "
          <> int.to_string(list.count(steps, fn(e) { e.3 }))
          <> " solutions shown",
        ),
        case failing {
          [] -> None
          _ -> Some("not passed: " <> string.join(failing, "; "))
        },
      ]
      |> option.values
      |> string.join(". ")
    }
  }
}

/// A concept record's lines, oldest first.
pub fn read_record(id: String) -> List(String) {
  coach.read_record(record_id(id))
}

/// Adds an event to the concept's record.
pub fn log(id: String, event: String, fields: List(#(String, Json))) -> Nil {
  coach.log(record_id(id), event, [#("concept", json.string(id)), ..fields])
}
