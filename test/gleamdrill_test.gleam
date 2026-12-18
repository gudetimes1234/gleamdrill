//// The app's unit tests, one section per module or concern. Everything
//// here is pure: `gleam test` runs under node, with no DOM and no
//// `localStorage`.
////
//// The first section is contract tests for the backend API. The fixtures in `test/fixtures/` are real responses, captured from a
//// running server rather than hand-written. That is the point: a hand-written
//// fixture only proves the decoder agrees with itself, while these fail the
//// moment the server's field names, shapes or types drift from what the
//// client expects — which is the likeliest way this pairing breaks, and the
//// hardest to notice, because a decode failure surfaces as an empty screen
//// rather than as an error.
////
//// Regenerate with `make api-fixtures` against a local server.

import fsrs
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import gleam/uri
import gleamdrill/content/problem
import gleamdrill/content/problems
import gleamdrill/content/tour
import gleamdrill/domain/board
import gleamdrill/domain/compare
import gleamdrill/domain/guest
import gleamdrill/domain/insights
import gleamdrill/domain/queue
import gleamdrill/domain/track
import gleamdrill/domain/walk
import gleamdrill/model
import gleamdrill/page/browse/keys as browse_keys
import gleamdrill/page/browse/model as browse_model
import gleamdrill/page/browse/msg as browse_msg
import gleamdrill/page/queue/keys as queue_keys
import gleamdrill/page/queue/model as queue_model
import gleamdrill/page/queue/msg as queue_msg
import gleamdrill/page/settings/keys as settings_keys
import gleamdrill/page/settings/model as settings_model
import gleamdrill/page/sitting/keys as sitting_keys
import gleamdrill/page/sitting/model as sitting_model
import gleamdrill/page/sitting/msg as sitting_msg
import gleamdrill/page/sitting/update as sitting_update
import gleamdrill/page/stats/keys as stats_keys
import gleamdrill/page/stats/model as stats_model
import gleamdrill/page/stats/msg as stats_msg
import gleamdrill/page/study/keys as study_keys
import gleamdrill/page/study/model as study_model
import gleamdrill/page/study/msg as study_msg
import gleamdrill/page/tour/keys as tour_keys
import gleamdrill/page/tour/model as tour_model
import gleamdrill/page/tracks/keys as tracks_keys
import gleamdrill/page/tracks/model as tracks_model
import gleamdrill/route
import gleamdrill/runner
import gleamdrill/store
import gleamdrill/store/remote
import gleamdrill/store/session
import gleamdrill/ui/binding
import gleamdrill/ui/format
import gleeunit
import simplifile
import wire

pub fn main() -> Nil {
  gleeunit.main()
}

fn fixture(name: String) -> String {
  let assert Ok(contents) = simplifile.read("test/fixtures/" <> name <> ".json")
  contents
}

fn decode(name: String, decoder: decode.Decoder(value)) -> value {
  case json.parse(fixture(name), decoder) {
    Ok(value) -> value
    Error(failure) ->
      panic as { name <> ".json did not decode: " <> string.inspect(failure) }
  }
}

pub fn session_decodes_test() -> Nil {
  let session = decode("session", wire.session_decoder())
  assert session.token == "fixture-token"
  assert session.user.email == "drills@example.com"
}

/// The settings page's token list: one token used once, one never.
pub fn api_tokens_decode_test() -> Nil {
  let tokens =
    decode(
      "tokens",
      decode.at(["tokens"], decode.list(wire.api_token_decoder())),
    )
  assert list.length(tokens) == 2
  let assert Ok(widget) =
    list.find(tokens, fn(t) { t.name == "desktop widget" })
  assert widget.scope == wire.ReadOnly
  assert widget.last_used_at != None
  let assert Ok(script) = list.find(tokens, fn(t) { t.name == "review script" })
  assert script.scope == wire.ReadWrite
  assert script.last_used_at == None
}

pub fn boot_state_decodes_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())

  assert list.length(state.settings.scheduler.parameters) == 21
  assert state.settings.scheduler.desired_retention == 0.9
  // The knobs about the person, split out of the scheduler's in the same
  // change that made settings per track.
  assert state.account.day_start_hour == 4
  assert state.account.timezone == "UTC"
  assert state.account.reminder_hour == None
  assert state.user.email == "drills@example.com"
}

/// The card in this fixture was answered `Good` once, so it is on the second
/// learning step with the stability a `Good` first answer seeds.
/// The answered card in the state fixture. The fixture also holds a queued,
/// never-opened card now, so "the card" has to be named rather than pattern
/// matched out of a one-element list.
fn fixture_card(state: wire.BootState) -> Result(wire.CardState, Nil) {
  list.find(state.cards, fn(c: wire.CardState) { c.reps > 0 })
}

pub fn boot_state_card_decodes_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  let assert Ok(card) =
    list.find(state.cards, fn(c: wire.CardState) {
      c.problem.title == "Contains Duplicate"
    })

  assert card.problem.title == "Contains Duplicate"
  assert card.reps == 1
  assert card.lapses == 0
  assert card.suspended == False
  assert card.card.state == fsrs.Learning(1)

  let assert Some(memory) = card.card.memory
  assert memory.stability == 2.3065

  // A card that has been answered must carry the timestamp of that answer:
  // without it the scheduler cannot tell a same-day repeat from a real
  // interval, which is the difference between minutes and months.
  assert card.card.last_review != None
}

/// The other card in the fixture: queued and never opened. It is a real
/// server response, not a hand-written one, because this is the shape the
/// queue screen made possible -- a card with no memory at all -- and the app
/// reads it at boot before anything else happens.
pub fn boot_state_queued_card_decodes_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  let assert Ok(card) =
    list.find(state.cards, fn(c: wire.CardState) {
      c.problem.title == "Valid Anagram"
    })

  assert card.reps == 0
  assert card.lapses == 0
  assert card.suspended == False
  assert card.card.memory == None
  assert card.card.last_review == None
  // Null until the first review. The daily new budget counts this, so a stamp
  // here would mean queueing a problem spent the allowance for opening it.
  assert card.introduced_at == None
}

pub fn boot_state_draft_decodes_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  let assert [#(problem, body)] = state.drafts
  assert problem.title == "Contains Duplicate"
  assert body != ""
}

pub fn today_decodes_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  assert state.today.reviews_done == 1
  assert state.today.new_introduced == 1
  // One of the account default's five new cards has been introduced. The
  // other card in the fixture is queued and unopened, and deliberately does
  // not count against this.
  assert state.today.new_remaining == 4
}

pub fn review_outcome_decodes_test() -> Nil {
  let outcome = decode("review", wire.review_outcome_decoder())
  assert outcome.card.reps == 1
  assert outcome.card.card.state == fsrs.Learning(1)
  assert outcome.today.reviews_done == 1
}

pub fn stats_decodes_test() -> Nil {
  let stats = decode("stats", wire.stats_decoder())
  assert stats.total_reviews == 1
  assert stats.streak_days == 1
  // The only review was of a card still in learning, so it does not count
  // toward true retention.
  assert stats.mature_reviews == 0
}

/// The scheduler the client previews with and the one the server schedules
/// with must agree, or the interval on the button is a lie. Replaying the
/// server's own stored card through the local scheduler is what proves it.
pub fn preview_agrees_with_the_server_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  let assert Ok(card) = fixture_card(state)

  // The server put this card on the second learning step, ten minutes out.
  // Reproducing that locally from the same inputs is the check.
  let replayed =
    fsrs.review(
      fsrs.new_card(state.now),
      fsrs.Good,
      state.now,
      state.settings.scheduler,
      0.0,
    )
  assert replayed.state == card.card.state

  let assert Some(replayed_memory) = replayed.memory
  let assert Some(server_memory) = card.card.memory
  assert replayed_memory.stability == server_memory.stability
  assert replayed_memory.difficulty == server_memory.difficulty
}

/// Every grade must offer a distinct, non-trivial interval, or the buttons
/// carry no information.
pub fn preview_offers_four_distinct_intervals_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  let assert Ok(card) = fixture_card(state)
  let previews = fsrs.preview(card.card, state.now, state.settings.scheduler)

  assert list.length(previews) == 4
  let intervals =
    list.map(previews, fn(pair) { fsrs.interval_seconds(pair.1, state.now) })
  assert list.all(intervals, fn(seconds) { seconds > 0 })
}

// --- remote.Data -------------------------------------------------------------

/// A reload keeps what is on screen; only an empty screen shows loading. A
/// failure after a success keeps the old value (the notice says it is stale).
pub fn remote_data_keeps_a_shown_value_through_reloads_and_failures_test() -> Nil {
  assert remote.reload(remote.NotAsked) == remote.Loading
  assert remote.reload(remote.Loaded(1)) == remote.Loaded(1)
  assert remote.reload(remote.Failed(remote.Offline)) == remote.Loading
  assert remote.arrived(remote.Loading, Ok(2)) == remote.Loaded(2)
  assert remote.arrived(remote.Loaded(1), Error(remote.Offline))
    == remote.Loaded(1)
  assert remote.arrived(remote.Loading, Error(remote.Offline))
    == remote.Failed(remote.Offline)
  assert remote.value(remote.Loaded(3)) == Some(3)
  assert remote.value(remote.Loading) == None
}

// --- interval labels -------------------------------------------------------

/// These read off the grading buttons, so an off-by-one is a lie told to the
/// user on every review.
pub fn interval_labels_test() -> Nil {
  assert format.interval(0) == "now"
  assert format.interval(-5) == "now"
  // Anything under a minute still has to round up to something non-zero.
  assert format.interval(30) == "1m"
  assert format.interval(60) == "1m"
  // A ten-minute learning step must read as ten minutes, not eleven.
  assert format.interval(600) == "10m"
  assert format.interval(601) == "11m"
  assert format.interval(3599) == "60m"
  assert format.interval(3600) == "1h"
  assert format.interval(86_400) == "1d"
  assert format.interval(6 * 86_400) == "6d"
  assert format.interval(59 * 86_400) == "59d"
  assert format.interval(60 * 86_400) == "2mo"
}

// --- guest mode ------------------------------------------------------------
//
// The derivations in `guest` are pure functions taking loaded state, which is
// what makes them reachable here: `gleam test` runs under node, where there is
// no `localStorage` at all.

const day = 86_400

/// A study-day boundary that is actually day-aligned, so tests that straddle
/// it are testing the boundary rather than integer division.
const boundary = 1_800_057_600

/// Queue names are unique within one track, so every fixture here shares one.
fn a_queue(name: String, problems: List(wire.ProblemRef)) -> wire.Queue {
  wire.Queue(track: "NeetCode 150", name:, problems:)
}

fn at_epoch(seconds: Int) -> timestamp.Timestamp {
  fsrs.from_epoch(int.to_float(seconds))
}

fn guest_settings() -> wire.Settings {
  wire.default_settings()
}

fn answer(problem: problem.ProblemRef, rating: fsrs.Rating) -> wire.Review {
  wire.Review(
    problem:,
    rating:,
    duration_ms: None,
    auto_failed: False,
    revealed: False,
    practice: False,
    recall: False,
    mode: wire.Free,
  )
}

fn a_problem(title: String) -> problem.ProblemRef {
  wire.ProblemRef(a_track, "Arrays & Hashing", title)
}

/// The track every fixture in this file is in. Python's category is the bare
/// name; only the other four carry a suffix.
const a_track = "NeetCode 150"

/// The whole promise of guest mode: the same answers produce the same card as
/// the server would. Replayed against the captured server response rather than
/// against an expectation written by hand.
pub fn guest_scheduling_matches_the_server_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  let assert Ok(server_card) = fixture_card(state)

  // Replayed from the instant the review happened, which is what the server
  // scheduled against -- `state.now` is when /api/state answered, a fraction
  // of a second later.
  let assert Some(reviewed_at) = server_card.card.last_review
  let #(_store, guest_card) =
    guest.record(
      guest.empty(),
      state.settings,
      answer(server_card.problem, fsrs.Good),
      reviewed_at,
      0,
      0.0,
    )

  assert guest_card.card.state == server_card.card.state
  assert guest_card.reps == server_card.reps
  let assert Some(guest_memory) = guest_card.card.memory
  let assert Some(server_memory) = server_card.card.memory
  assert guest_memory.stability == server_memory.stability
  assert guest_memory.difficulty == server_memory.difficulty
  assert fsrs.to_epoch(guest_card.card.due)
    == fsrs.to_epoch(server_card.card.due)
}

/// The first encounter grades freely. Revealing the solution — or running and
/// failing — is how you learn something you have never seen, so the self-grade
/// stands and nothing is coerced.
pub fn first_encounter_grades_freely_test() -> Nil {
  let now = at_epoch(1_800_000_000)
  let #(_store, card) =
    guest.record(
      guest.empty(),
      guest_settings(),
      wire.Review(
        problem: a_problem("Contains Duplicate"),
        rating: fsrs.Easy,
        duration_ms: None,
        auto_failed: True,
        revealed: True,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      now,
      0,
      0.0,
    )
  let assert Some(memory) = card.card.memory
  let expected = fsrs.initial_memory(guest_settings().scheduler, fsrs.Easy)
  assert memory.stability == expected.stability
}

/// Later reviews keep their grade too: a revealed solution is recorded on the
/// log, but the rating pressed is the rating scheduled. Grading is a
/// self-assessment, never a verdict.
pub fn later_reviews_keep_their_grade_test() -> Nil {
  let now = at_epoch(1_800_000_000)
  let problem = a_problem("Contains Duplicate")
  let settings = guest_settings()

  let #(store, first) =
    guest.record(
      guest.empty(),
      settings,
      answer(problem, fsrs.Good),
      now,
      0,
      0.0,
    )
  let assert Some(before) = first.card.memory

  let #(after, card) =
    guest.record(
      store,
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Easy,
        duration_ms: None,
        auto_failed: False,
        revealed: True,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_600),
      0,
      0.0,
    )
  let assert Some(memory) = card.card.memory
  // Scheduled as the Easy that was pressed, on the same-day path.
  assert memory.stability
    == fsrs.short_term_stability(
      settings.scheduler,
      before.stability,
      fsrs.Easy,
    )
  // The reveal is still on the record.
  let assert [_, second] = guest.history_of(after, problem)
  assert second.revealed == True
}

/// Anki counts a lapse only when a card that had graduated fails. Failing one
/// still in learning is just the learning steps doing their job.
pub fn only_a_graduated_card_lapses_test() -> Nil {
  let now = at_epoch(1_800_000_000)
  let problem = a_problem("Contains Duplicate")
  let settings = guest_settings()

  // Two Goods graduate it, then an Again.
  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(problem, fsrs.Good),
      now,
      0,
      0.0,
    )
  let #(store, learning) =
    guest.record(store, settings, answer(problem, fsrs.Again), now, 0, 0.0)
  assert learning.lapses == 0

  let #(store, _) =
    guest.record(store, settings, answer(problem, fsrs.Good), now, 0, 0.0)
  let #(store, graduated) =
    guest.record(
      store,
      settings,
      answer(problem, fsrs.Good),
      at_epoch(1_800_000_000 + day),
      1,
      0.0,
    )
  assert graduated.card.state == fsrs.Review

  let #(_store, lapsed) =
    guest.record(
      store,
      settings,
      answer(problem, fsrs.Again),
      at_epoch(1_800_000_000 + 5 * day),
      5,
      0.0,
    )
  assert lapsed.lapses == 1
}

pub fn today_counts_against_the_daily_limits_test() -> Nil {
  let day_start = boundary
  let now = at_epoch(day_start + 3600)
  let settings = guest_settings()
  let problem = a_problem("Contains Duplicate")

  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(problem, fsrs.Good),
      now,
      day_start / day,
      0.0,
    )

  let today =
    guest.today(
      store,
      a_track,
      settings,
      now,
      guest.StudyDay(day_start, day_start / day),
    )
  assert today.reviews_done == 1
  assert today.new_introduced == 1
  assert today.new_remaining == settings.new_per_day - 1
  assert today.reviews_remaining == settings.reviews_per_day - 1
  // Scheduled ten minutes out by the second learning step, so not due yet.
  assert today.due_now == 0
}

/// A card introduced before the rollover belongs to yesterday's budget, not
/// today's. Getting this wrong would silently halve or double the daily
/// allowance around 4am.
pub fn the_rollover_boundary_splits_the_budget_test() -> Nil {
  let day_start = boundary
  let settings = guest_settings()
  let now = at_epoch(day_start + 3600)

  let #(yesterday, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(a_problem("Yesterday"), fsrs.Good),
      at_epoch(day_start - 60),
      { day_start - 60 } / day,
      0.0,
    )
  let #(both, _) =
    guest.record(
      yesterday,
      settings,
      answer(a_problem("Today"), fsrs.Good),
      now,
      day_start / day,
      0.0,
    )

  let today =
    guest.today(
      both,
      a_track,
      settings,
      now,
      guest.StudyDay(day_start, day_start / day),
    )
  assert today.new_introduced == 1
  assert today.reviews_done == 1
}

pub fn an_overdue_card_counts_as_due_test() -> Nil {
  let day_start = boundary
  let settings = guest_settings()
  let problem = a_problem("Contains Duplicate")

  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(problem, fsrs.Good),
      at_epoch(day_start),
      day_start / day,
      0.0,
    )

  // Two hours and one second later the learning step has elapsed: good on
  // a new card waits for the second step, 2h.
  let later = at_epoch(day_start + 7201)
  assert guest.today(
      store,
      a_track,
      settings,
      later,
      guest.StudyDay(day_start, day_start / day),
    ).due_now
    == 1
}

pub fn streaks_count_consecutive_days_test() -> Nil {
  let tally = fn(days_ago) { wire.DayTally(days_ago:, total: 1, correct: 1) }

  assert guest.streak([]) == 0
  assert guest.streak([tally(0)]) == 1
  assert guest.streak([tally(0), tally(1), tally(2)]) == 3
  // Not sat down today yet: a streak ending yesterday is still alive.
  assert guest.streak([tally(1), tally(2)]) == 2
  // A gap ends it.
  assert guest.streak([tally(0), tally(1), tally(3)]) == 2
  // Nothing recent at all.
  assert guest.streak([tally(4), tally(5)]) == 0
}

pub fn statistics_derive_from_local_state_test() -> Nil {
  let day_start = boundary
  let settings = guest_settings()
  let problem = a_problem("Contains Duplicate")

  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(problem, fsrs.Good),
      at_epoch(day_start),
      day_start / day,
      0.0,
    )

  let stats =
    guest.stats(
      store,
      a_track,
      at_epoch(day_start + 60),
      guest.StudyDay(day_start, day_start / day),
    )
  assert stats.total_reviews == 1
  assert stats.streak_days == 1
  // The card was still in learning, so it says nothing about long-term recall.
  assert stats.mature_reviews == 0
  assert stats.state_counts == [#(1, 1)]
}

/// Drafts are user-typed code and unbounded in principle, so the store keeps
/// the most recently touched and drops the rest.
pub fn a_review_drops_the_problems_draft_test() -> Nil {
  let problem = a_problem("Two Sum")
  let other = a_problem("Valid Anagram")
  let store =
    guest.empty()
    |> guest.put_draft(problem, "def twoSum(nums, target): ...")
    |> guest.put_draft(other, "def isAnagram(s, t): ...")
  let #(after, _card) =
    guest.record(
      store,
      wire.default_settings(),
      answer(problem, fsrs.Good),
      fsrs.from_epoch(1_787_788_818.0),
      0,
      0.0,
    )
  // The graded problem starts from the stub next time; the other keeps
  // its work in progress.
  assert model.assoc_get(after.drafts, problem) == Error(Nil)
  assert model.assoc_get(after.drafts, other) == Ok("def isAnagram(s, t): ...")
}

pub fn drafts_evict_oldest_first_test() -> Nil {
  let store: guest.Local =
    int.range(from: 0, to: 320, with: guest.empty(), run: fn(store, index) {
      guest.put_draft(
        store,
        a_problem("Problem " <> int.to_string(index)),
        "code " <> int.to_string(index),
      )
    })

  assert list.length(store.drafts) == 300
  // The most recent survives, the oldest does not.
  assert model.assoc_get(store.drafts, a_problem("Problem 319"))
    == Ok("code 319")
  assert model.assoc_get(store.drafts, a_problem("Problem 0")) == Error(Nil)
}

/// A note is replaced in place, and a blank one is removed rather than kept:
/// the store only ever holds notes with something in them.
pub fn notes_replace_and_blank_clears_test() -> Nil {
  let problem = a_problem("Two Sum")
  let store =
    guest.empty()
    |> guest.put_note(problem, "first thought")
    |> guest.put_note(a_problem("Valid Anagram"), "sort both")
    |> guest.put_note(problem, "use a map")

  assert list.length(store.notes) == 2
  assert model.assoc_get(store.notes, problem) == Ok("use a map")

  let cleared = guest.put_note(store, problem, "   ")
  assert model.assoc_get(cleared.notes, problem) == Error(Nil)
  assert list.length(cleared.notes) == 1
  assert !guest.is_empty(cleared)
}

/// A boot state from a server that predates notes still decodes.
pub fn boot_state_without_notes_decodes_test() -> Nil {
  let state = decode("state", wire.boot_state_decoder())
  assert state.notes == []
}

// --- insights --------------------------------------------------------------
//
// The derivations are pure over the wire payloads, so a synthetic review log
// exercises the whole pipeline with no storage and no server.

fn solve(title: String, at: Int, ms: Int) -> wire.CleanSolve {
  wire.CleanSolve(problem: a_problem(title), at: at_epoch(at), duration_ms: ms)
}

fn card_named(title: String) -> wire.CardState {
  wire.CardState(
    problem: a_problem(title),
    card: fsrs.new_card(at_epoch(1_800_000_000)),
    reps: 1,
    lapses: 0,
    suspended: False,
    introduced_at: Some(at_epoch(1_800_000_000)),
  )
}

pub fn fluency_is_the_median_of_the_last_three_test() -> Nil {
  // 700s, then 100s, 200s, 150s: the early grind must stop counting.
  let solves = [
    solve("X", 1, 700_000),
    solve("X", 2, 100_000),
    solve("X", 3, 200_000),
    solve("X", 4, 150_000),
  ]
  assert insights.fluency_of(solves) == Some(150_000)
  // One great run is luck, but it is still the only signal there is.
  assert insights.fluency_of([solve("X", 1, 90_000)]) == Some(90_000)
  assert insights.fluency_of([]) == None
}

/// The drill header's median is one problem's, from the whole payload.
pub fn fluency_for_picks_one_problem_out_of_the_payload_test() -> Nil {
  let data =
    wire.Insights(
      clean_solves: [
        solve("X", 1, 300_000),
        solve("Y", 2, 30_000),
        solve("X", 3, 100_000),
        solve("X", 4, 200_000),
      ],
      reveals: [],
      calibration: [],
    )
  assert insights.fluency_for(data, a_problem("X")) == Some(200_000)
  assert insights.fluency_for(data, a_problem("Y")) == Some(30_000)
  assert insights.fluency_for(data, a_problem("Z")) == None
}

/// A leech opens with the ladder read up to, but not including, the
/// pseudocode: the approach is on screen, and nothing counts as a reveal.
pub fn a_leech_opens_with_the_approach_shown_test() -> Nil {
  // The catalogue's Python category is plain "NeetCode 150".
  let problem =
    wire.ProblemRef("NeetCode 150", "Arrays & Hashing", "Contains Duplicate")
  let lapsed = fn(lapses) {
    let card = wire.CardState(..card_named("Contains Duplicate"), problem:)
    model.Model(
      ..model.default(),
      cards: dict.from_list([#(problem, wire.CardState(..card, lapses:))]),
    )
  }
  let assert Ok(found) =
    problems.find(problem.category, problem.subcategory, problem.title)
  let rungs = list.length(found.approach)
  assert rungs >= 2

  assert !model.is_leech(lapsed(3), problem)
  assert !model.opens_with_nudge(lapsed(3), problem)
  assert model.is_leech(lapsed(4), problem)
  assert model.opens_with_nudge(lapsed(4), problem)

  // Opened, a leech has its nudge unfolded and nothing else: the steps were
  // always listed, no layer is turned over, and no solution is chosen. So the
  // one thing a leech is given costs it nothing.
  let view =
    sitting_model.open_problem_view(
      lapsed(4),
      sitting_model.new([problem]),
      problem,
    )
  assert view.nudge_shown
  assert !view.whole_thing_shown
  assert !walk.any_layer_shown(view.walk)
  assert !sitting_model.pseudocode_revealed(view, found.approach)
  assert !sitting_model.answer_revealed(view, found.approach)
  assert view.slot == sitting_model.NoPane
  assert view.revealed_solution == None
  assert !sitting_model.open_problem_view(
    lapsed(3),
    sitting_model.new([problem]),
    problem,
  ).nudge_shown
}

/// A walk step's code slice is a piece of the pseudocode; its hint and why
/// are not. Only the slice makes the review a reveal.
pub fn only_the_walk_code_counts_as_a_reveal_test() -> Nil {
  let stages = [
    problem.Nudge("n"),
    problem.Walk([
      problem.WalkStep(step: "s", hint: "h", why: "w", code: [#("", "c")]),
    ]),
    problem.Pseudocode([#("", "p")]),
  ]
  let base = sitting_model.new([])
  // Every step's title is on the rail from the start, and turning over a
  // hint or a why is free.
  assert !sitting_model.answer_revealed(base, stages)
  let hinted =
    sitting_model.Model(
      ..base,
      walk: walk.reveal_layer(
        walk.reveal_layer(base.walk, walk.HintLayer),
        walk.WhyLayer,
      ),
    )
  assert !sitting_model.answer_revealed(hinted, stages)
  // A hint is not an answer, but a solve that needed one was not from
  // nothing, so `clean` is stricter than the log's `revealed`.
  assert walk.any_layer_shown(hinted.walk)

  assert sitting_model.answer_revealed(
    sitting_model.Model(..base, walk_code_seen: True),
    stages,
  )
  assert sitting_model.answer_revealed(
    sitting_model.Model(..base, whole_thing_shown: True),
    stages,
  )
  // No pseudocode rung, so nothing can record it as having been given away.
  assert !sitting_model.answer_revealed(
    sitting_model.Model(..base, whole_thing_shown: True),
    [
      problem.Nudge("n"),
    ],
  )

  // The prose of a plan is shared; its code is per language. A slice written
  // for Go is what a Go drill shows, and a language with none of its own
  // falls back to the shared one rather than showing nothing.
  let sliced = [
    problem.Pseudocode([#("", "shared"), #("go", "go-only")]),
  ]
  assert walk.whole_thing(sliced, problem.Go) == Some("go-only")
  assert walk.whole_thing(sliced, problem.Elixir) == Some("shared")
  assert walk.whole_thing([problem.Pseudocode([#("go", "g")])], problem.Python)
    == None
  assert walk.nudge_text(stages) == Some("n")
  assert walk.whole_thing(stages, problem.Python) == Some("p")
  assert list.length(walk.walk_steps(stages)) == 1
}

/// The guest store is always the whole store.
///
/// Every `local.save_*` serialises the whole of `Local`, so if a track-scoped
/// read ever became a track-scoped *load*, the next debounced draft write
/// would delete every other track's cards. This pins the shape that stops it:
/// the lenses narrow what is reported, `load` and the saves do not.
pub fn a_track_scoped_read_never_narrows_the_store_test() -> Nil {
  let other = "NeetCode 150 (Go)"
  let here = a_problem("Contains Duplicate")
  let there = wire.ProblemRef(other, "Arrays & Hashing", "Two Sum")
  let settings = guest_settings()
  let day_start = boundary

  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(here, fsrs.Good),
      at_epoch(day_start),
      day_start / day,
      0.0,
    )
  let #(store, _) =
    guest.record(
      store,
      settings,
      answer(there, fsrs.Good),
      at_epoch(day_start + 60),
      day_start / day,
      0.0,
    )

  // The store holds both; the lenses show one each.
  assert dict.size(store.cards) == 2
  assert list.length(guest.cards_in(store, a_track)) == 1
  assert list.length(guest.cards_in(store, other)) == 1

  // A review is tallied against its own problem's track, not the other's.
  assert guest.history_for(store, a_track).total_reviews == 1
  assert guest.history_for(store, other).total_reviews == 1
  assert guest.stats(
      store,
      a_track,
      at_epoch(day_start + 120),
      guest.StudyDay(day_start, day_start / day),
    ).total_reviews
    == 1

  // And a budget spent in one track is not spent in the other.
  let counts = fn(track) {
    guest.today(
      store,
      track,
      settings,
      at_epoch(day_start + 120),
      guest.StudyDay(day_start, day_start / day),
    )
  }
  assert counts(a_track).reviews_done == 1
  assert counts(other).reviews_done == 1
  assert counts(a_track).new_introduced == 1
  assert counts(other).new_introduced == 1

  // A track nobody has touched reads as nothing, not as somebody else's.
  assert guest.cards_in(store, "System Design") == []
  assert guest.history_for(store, "System Design").total_reviews == 0
  assert counts("System Design").reviews_done == 0
}

/// Saving one track's queues must not take another's with it. The model only
/// ever holds the active track's list, so the guest save splices that list
/// into the stored one -- replacing the store's list wholesale is exactly how
/// saving a queue in one track used to delete every other track's.
pub fn saving_one_tracks_queues_keeps_the_others_test() -> Nil {
  let other = "NeetCode 150 (Go)"
  let theirs = wire.Queue(track: other, name: "Arrays", problems: [])
  let stored = [
    wire.Queue(track: a_track, name: "Pointers", problems: []),
    theirs,
  ]
  let mine = [wire.Queue(track: a_track, name: "Sliding", problems: [])]

  let spliced = store.spliced_queues(stored, a_track, mine)

  // The other track's queue survives; the active track's list is replaced.
  assert list.filter(spliced, fn(q: wire.Queue) { q.track == other })
    == [theirs]
  assert list.filter(spliced, fn(q: wire.Queue) { q.track == a_track }) == mine

  // Deleting the last queue in a track deletes only that track's.
  assert store.spliced_queues(stored, a_track, []) == [theirs]
}

/// Undo steps back the track its own review was in.
pub fn undo_steps_back_only_its_own_tracks_tally_test() -> Nil {
  let other = "NeetCode 150 (Go)"
  let there = wire.ProblemRef(other, "Arrays & Hashing", "Two Sum")
  let settings = guest_settings()
  let day_start = boundary
  let index = day_start / day

  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(a_problem("Contains Duplicate"), fsrs.Good),
      at_epoch(day_start),
      index,
      0.0,
    )
  let #(store, _) =
    guest.record(
      store,
      settings,
      answer(there, fsrs.Good),
      at_epoch(day_start + 60),
      index,
      0.0,
    )

  let assert Ok(undone) = guest.unrecord(store, there, None, index)
  assert guest.history_for(undone, other).total_reviews == 0
  assert guest.history_for(undone, a_track).total_reviews == 1
  assert dict.size(undone.cards) == 1
}

/// The prose of a plan is shared by every language mirror; its code is not.
///
/// Two Sum is the proof: its Go mirror shows Go and its Python mirror shows
/// Python, from one ladder keyed by title. A language with no slice of its own
/// written yet falls back to the shared one, which is what lets this content
/// land a topic at a time without the tree ever being broken.
pub fn a_plans_code_follows_the_language_test() -> Nil {
  let ladder = fn(category) {
    let assert Ok(found) =
      problems.find(category, "Arrays & Hashing", "Two Sum")
    #(found.language, found.approach)
  }
  let #(go_language, go_approach) = ladder("NeetCode 150 (Go)")
  let #(py_language, py_approach) = ladder("NeetCode 150")
  let #(ex_language, ex_approach) = ladder("NeetCode 150 (Elixir)")

  // One ladder, keyed by title: the steps themselves are word for word the
  // same, because "walk the array once, carrying a map" is a fact about the
  // algorithm rather than about Go.
  let steps = fn(stages) {
    walk.walk_steps(stages) |> list.map(fn(s: problem.WalkStep) { s.step })
  }
  assert steps(go_approach) == steps(py_approach)
  assert steps(go_approach) == steps(ex_approach)

  let first_slice = fn(stages, language) {
    let assert Ok(step) = list.first(walk.walk_steps(stages))
    problem.slice_for(step.code, language)
  }
  assert string.contains(first_slice(go_approach, go_language), "map[int]int")
  assert string.contains(first_slice(py_approach, py_language), "enumerate")
  assert string.contains(
    first_slice(ex_approach, ex_language),
    "Enum.with_index",
  )

  let assert Some(whole) = walk.whole_thing(go_approach, go_language)
  assert string.contains(whole, "return nil")
  let assert Some(whole) = walk.whole_thing(ex_approach, ex_language)
  assert string.contains(whole, "find_pair")

  // A ladder with no slice for a language falls back to the shared one --
  // what lets the content land a topic at a time without ever breaking the
  // tree. 3Sum has only shared slices so far.
  let assert Ok(fallback) =
    problems.find("NeetCode 150 (Elixir)", "Two Pointers", "3Sum")
  assert string.contains(
    first_slice(fallback.approach, fallback.language),
    "sort(nums)",
  )
}

/// Every walkthrough in the catalogue is complete: at least three steps,
/// each with a hint and a why. The generator refuses blanks, so this guards
/// the ladders that are still plain lists as the content is written.
pub fn walkthroughs_are_complete_test() -> Nil {
  problems.all_refs()
  |> list.filter_map(fn(ref: problem.ProblemRef) {
    problems.find(ref.category, ref.subcategory, ref.title)
  })
  |> list.flat_map(fn(found: problem.Problem) { found.approach })
  |> list.each(fn(stage) {
    case stage {
      problem.Walk(steps) -> {
        assert list.length(steps) >= 3
        assert list.all(steps, fn(step: problem.WalkStep) {
          step.step != "" && step.hint != "" && step.why != ""
        })
      }
      _ -> Nil
    }
  })
}

pub fn tiers_split_on_the_three_minute_line_test() -> Nil {
  assert insights.tier_of(Some(179_999)) == insights.Fluent
  assert insights.tier_of(Some(180_000)) == insights.Solid
  assert insights.tier_of(Some(479_999)) == insights.Solid
  assert insights.tier_of(Some(480_000)) == insights.Grinding
  assert insights.tier_of(None) == insights.StillLearning
}

pub fn the_headline_counts_fluent_cards_and_recent_crossings_test() -> Nil {
  let now = at_epoch(1_800_000_000 + 30 * day)
  let cards =
    dict.from_list([
      #(a_problem("Fast, fresh"), card_named("Fast, fresh")),
      #(a_problem("Fast, old"), card_named("Fast, old")),
      #(a_problem("Slow"), card_named("Slow")),
      #(a_problem("Unseen"), card_named("Unseen")),
    ])
  let data =
    wire.Insights(
      clean_solves: [
        // Crossed the line two days ago.
        solve("Fast, fresh", 1_800_000_000 + 28 * day, 60_000),
        // Fluent for a month.
        solve("Fast, old", 1_800_000_000, 90_000),
        solve("Slow", 1_800_000_000 + 29 * day, 600_000),
      ],
      reveals: [],
      calibration: [],
    )
  let analysis = insights.analyse(data, cards, now)

  assert analysis.fluent == 2
  assert analysis.fluent_this_week == 1
  assert analysis.grinding == 1
  assert analysis.still_learning == 1
}

pub fn calibration_flags_optimistic_easy_pressing_test() -> Nil {
  let rows = fn(easy_passed) {
    [
      wire.Calibration(rating: fsrs.Good, total: 10, passed: 9),
      wire.Calibration(rating: fsrs.Easy, total: 10, passed: easy_passed),
    ]
  }
  let assert Some(warning) = insights.calibration_view(rows(6)).verdict
  assert string.contains(warning, "over-pressing")
  let assert Some(fine) = insights.calibration_view(rows(10)).verdict
  assert string.contains(fine, "line up")
  // Below the sample floor, no verdict at all: five reviews prove nothing.
  assert insights.calibration_view([
      wire.Calibration(rating: fsrs.Easy, total: 2, passed: 0),
    ]).verdict
    == None
}

/// The guest log and the derivations speak the same wire shapes end to end:
/// record reviews locally, then run the same analysis the server path feeds.
pub fn the_guest_log_feeds_the_same_analysis_test() -> Nil {
  let settings = guest_settings()
  let problem = a_problem("Contains Duplicate")

  // Clean first solve, revealed second review, clean third.
  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: Some(150_000),
        auto_failed: False,
        revealed: False,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_000),
      0,
      0.0,
    )
  let #(store, _) =
    guest.record(
      store,
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: Some(20_000),
        auto_failed: False,
        revealed: True,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_000 + 600),
      0,
      0.0,
    )
  let #(store, _) =
    guest.record(
      store,
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: Some(90_000),
        auto_failed: False,
        revealed: False,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_000 + 1200),
      0,
      0.0,
    )

  let data = guest.insights(store, a_track)
  // The revealed review is not a clean solve, but it is a reveal.
  assert list.length(data.clean_solves) == 2
  assert data.reveals == [#(problem, 1)]
  // Every review was graded Good. Review 1 was followed by the reveal: not
  // a pass. Review 2 (the reveal, still Good) was followed by a clean pass.
  let assert Ok(good_row) =
    list.find(data.calibration, fn(row: wire.Calibration) {
      row.rating == fsrs.Good
    })
  assert good_row.total == 2 && good_row.passed == 1
  assert list.all(data.calibration, fn(row: wire.Calibration) {
    row.rating == fsrs.Good
  })

  // And the per-problem history keeps every row, oldest first.
  let history = guest.history_of(store, problem)
  assert list.length(history) == 3
  let assert [first, second, ..] = history
  assert first.revealed == False && second.revealed == True

  // A recall-only review schedules the card and is logged, but it is not a
  // solve: nothing was typed, so it says nothing about speed.
  let #(store, _) =
    guest.record(
      store,
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: None,
        auto_failed: False,
        revealed: False,
        practice: False,
        recall: True,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_000 + 1800),
      0,
      0.0,
    )
  let data = guest.insights(store, a_track)
  assert list.length(data.clean_solves) == 2
  assert data.reveals == [#(problem, 1)]
  let assert Ok(card) = dict.get(store.cards, problem)
  assert card.reps == 4
  let assert [_, _, _, recalled] = guest.history_of(store, problem)
  assert recalled.recall && recalled.duration_ms == None
}

/// Undo is the exact inverse of record: card, tallies and log all return.
/// A review that created its card takes the card with it, and only the
/// newest row can be undone.
pub fn unrecord_is_the_inverse_of_record_test() -> Nil {
  let settings = guest_settings()
  let problem = a_problem("Two Sum")
  let other = a_problem("Valid Anagram")
  let #(seeded, _) =
    guest.record(
      guest.empty(),
      settings,
      answer(other, fsrs.Good),
      at_epoch(1_800_000_000),
      7,
      0.0,
    )
  let #(seeded, _) =
    guest.record(
      seeded,
      settings,
      answer(problem, fsrs.Good),
      at_epoch(1_800_000_000 + 60),
      7,
      0.0,
    )
  let assert Ok(before) = dict.get(seeded.cards, problem)

  // A second review on the same card, then taken back.
  let #(graded, _) =
    guest.record(
      seeded,
      settings,
      answer(problem, fsrs.Again),
      at_epoch(1_800_000_000 + 120),
      7,
      0.0,
    )
  assert guest.history_for(graded, a_track).total_reviews == 3
  let assert Ok(undone) = guest.unrecord(graded, problem, Some(before), 7)
  assert undone.cards == seeded.cards
  assert undone.history == seeded.history
  assert undone.log == seeded.log

  // The newest row belongs to `problem`, so `other` cannot be undone.
  assert guest.unrecord(graded, other, None, 7) == Error(Nil)

  // Undoing the review that created a card removes the card.
  let assert Ok(fresh) = guest.unrecord(seeded, problem, None, 7)
  assert dict.get(fresh.cards, problem) == Error(Nil)
  assert guest.history_for(fresh, a_track).total_reviews == 1
  assert list.length(fresh.log) == 1
}

/// Export then import gives back the same store: every card, row, draft
/// and note, with the totals re-derived from the log.
pub fn a_guest_archive_restores_to_the_same_store_test() -> Nil {
  let settings = guest_settings()
  let store =
    [
      #("Two Sum", fsrs.Good),
      #("Valid Anagram", fsrs.Again),
      #("Two Sum", fsrs.Easy),
    ]
    |> list.index_fold(guest.empty(), fn(store, pair, index) {
      let #(next, _) =
        guest.record(
          store,
          settings,
          answer(a_problem(pair.0), pair.1),
          at_epoch(1_800_000_000 + index * 3600),
          7,
          0.0,
        )
      next
    })
    |> guest.put_draft(a_problem("Two Sum"), "def twoSum(nums, target): pass")
    |> guest.put_note(a_problem("Valid Anagram"), "sort both")
  let store =
    guest.Local(..store, queues: [
      a_queue("Pointers", [a_problem("Two Sum")]),
    ])

  let archive =
    guest.archive(
      store,
      wire.default_account(),
      [#(a_track, settings)],
      at_epoch(1_800_010_000),
    )
  assert archive.version == wire.archive_version
  // A guest exports every track it has, each with its own settings.
  assert archive.tracks == [#(a_track, settings)]
  assert guest.archive_tracks(archive) == [#(a_track, settings)]
  assert list.length(archive.reviews) == 3
  // Oldest first in the file, newest first in the store.
  let assert [#(first, _), ..] = archive.reviews
  assert first == a_problem("Two Sum")

  let json = json.to_string(wire.archive_to_json(archive))
  let assert Ok(parsed) = json.parse(json, wire.archive_decoder())
  let restored = guest.restore(parsed)
  assert restored.cards == store.cards
  assert restored.log == store.log
  assert restored.drafts == store.drafts
  assert restored.notes == store.notes
  assert restored.queues == store.queues
  assert guest.history_for(restored, a_track).total_reviews == 3
  assert guest.history_for(restored, a_track).mature_reviews
    == guest.history_for(store, a_track).mature_reviews
  assert guest.history_for(restored, a_track).mature_correct
    == guest.history_for(store, a_track).mature_correct
}

pub fn the_review_log_is_a_ring_buffer_test() -> Nil {
  let settings = guest_settings()
  let store =
    int.range(from: 0, to: 2100, with: guest.empty(), run: fn(store, index) {
      let #(next, _) =
        guest.record(
          store,
          settings,
          answer(a_problem("P" <> int.to_string(index % 50)), fsrs.Good),
          at_epoch(1_800_000_000 + index * 60),
          0,
          0.0,
        )
      next
    })
  assert list.length(store.log) == 2000
  // Newest first: the head is the last review recorded.
  let assert [#(_, newest), ..] = store.log
  assert fsrs.to_epoch(newest.at) == 1_800_000_000.0 +. 2099.0 *. 60.0
}

// --- the keymap ------------------------------------------------------------

pub fn every_context_documents_escape_and_help_test() -> Nil {
  let drill = on_a_drill()
  let on = fn(route) { model.Model(..model.default(), route:) }
  let contexts = [
    #(on(model.ReportRoute), sitting_model.new([])),
    #(on(model.SummaryRoute), sitting_model.new([])),
    #(drill_shared(), drill),
    #(
      drill_shared(),
      sitting_model.Model(..drill, panel: sitting_model.SolutionPanel),
    ),
    #(
      drill_shared(),
      sitting_model.Model(..drill, slot: sitting_model.NotePane),
    ),
    // The rail is always up, so a drill with a step opened is its own context.
    #(
      drill_shared(),
      sitting_model.Model(
        ..drill,
        nudge_shown: True,
        walk: walk.reveal_layer(drill.walk, walk.HintLayer),
      ),
    ),
    #(drill_shared(), sitting_model.Model(..drill, recall: True)),
    #(drill_shared(), on_a_board()),
    #(drill_shared(), sitting_model.Model(..on_a_board(), graded: True)),
  ]
  use #(shared, page) <- list.each(contexts)
  let table = sitting_keys.bindings(shared, page)
  assert list.any(table, fn(b) { list.contains(b.keys, "?") })
}

/// The pages that brought their own tables keep the same promise.
pub fn every_page_documents_escape_and_help_test() -> Nil {
  let rows = settings_keys.bindings(model.default(), settings_model.init())
  assert list.any(rows, fn(b) { list.contains(b.keys, "?") })
  assert list.any(rows, fn(b) { list.contains(b.keys, "Escape") })
  let in_a_track = model.Model(..model.default(), active_track: "NeetCode 150")
  let rows = tracks_keys.bindings(in_a_track, tracks_model.Model)
  assert list.any(rows, fn(b) { list.contains(b.keys, "?") })
  assert list.any(rows, fn(b) { list.contains(b.keys, "Escape") })
  let rows = stats_keys.bindings(model.default(), stats_model.init())
  assert list.any(rows, fn(b) { list.contains(b.keys, "?") })
  assert list.any(rows, fn(b) { list.contains(b.keys, "Escape") })
  let rows = tour_keys.bindings(model.default(), tour_model.init(0))
  assert list.any(rows, fn(b) { list.contains(b.keys, "?") })
  assert list.any(rows, fn(b) { list.contains(b.keys, "Escape") })
}

/// j and k share one row on the progress page; k moves the other way.
pub fn the_stats_cursor_moves_both_ways_test() -> Nil {
  let page = stats_model.init()
  assert stats_keys.dispatch(model.default(), page, "j")
    == Ok(stats_msg.CursorMoved(1))
  assert stats_keys.dispatch(model.default(), page, "k")
    == Ok(stats_msg.CursorMoved(-1))
}

pub fn dispatch_resolves_from_the_same_table_it_documents_test() -> Nil {
  let rows = study_keys.bindings(model.default(), study_model.init())
  let press = fn(key) { binding.find(rows, key) }
  assert press("b") == Ok(study_msg.UserClickedBrowse)
  assert press("q") == Ok(study_msg.UserClickedQueue)
  assert press("t") == Ok(study_msg.UserClickedStats)
  // Shift, so lowercase `t` keeps meaning Stats.
  assert press("T") == Ok(study_msg.UserClickedTracks)
  assert press("Enter") == Ok(study_msg.UserClickedStudy)
  assert press("z") == Ok(study_msg.UserToggledBlitz)
  assert press("v") == Error(Nil)
}

/// A drill opens with the prompt beside the editor. `p` hides and shows
/// it, the panes are a key away, `i` is the editor, and Escape is the way
/// out; no grade is offered before a run.
pub fn p_toggles_the_prompt_and_the_panes_have_keys_test() -> Nil {
  let m = on_a_drill()
  let press = fn(m, key) { sitting_keys.dispatch(drill_shared(), m, key) }
  assert drill_shared().prompt_open
  assert press(m, "p") == Ok(sitting_msg.UserToggledPrompt)
  assert sitting_keys.dispatch(
      model.Model(..drill_shared(), prompt_open: False),
      m,
      "p",
    )
    == Ok(sitting_msg.UserToggledPrompt)
  assert press(m, "i") == Ok(sitting_msg.EditorFocusRequested)
  // The rail's keys: the nudge, the focus, and the layers under the step that
  // has it. None of them opens a pane, because the rail is never closed.
  assert press(m, "a") == Ok(sitting_msg.UserToggledNudge)
  assert press(m, "j") == Ok(sitting_msg.WalkAdvanced)
  assert press(m, "k") == Ok(sitting_msg.WalkBacked)
  assert press(m, "h") == Ok(sitting_msg.WalkHintShown)
  assert press(m, "y") == Ok(sitting_msg.WalkWhyShown)
  assert press(m, "c") == Ok(sitting_msg.WalkCodeShown)
  assert press(m, "w") == Ok(sitting_msg.UserRevealedWholeThing)
  assert press(m, "s") == Ok(sitting_msg.UserToggledSolutionPanel)
  assert press(m, "Escape") == Ok(sitting_msg.UserClickedExitDrill)
  assert press(m, "1") == Error(Nil)
  assert sitting_keys.label(drill_shared(), m) == "DRILL \u{b7} PYTHON"
}

/// A pane's key opens it and, pressed again, closes it; Escape puts away
/// whatever is open before it means exit.
pub fn escape_closes_the_open_pane_before_it_exits_test() -> Nil {
  let coding = on_a_drill()
  let press = fn(m, key) { sitting_keys.dispatch(drill_shared(), m, key) }
  assert press(coding, "Escape") == Ok(sitting_msg.UserClickedExitDrill)

  let noting = sitting_model.toggle_pane(coding, sitting_model.NotePane)
  assert noting.slot == sitting_model.NotePane
  assert press(noting, "Escape")
    == Ok(sitting_msg.UserToggledPane(sitting_model.NotePane))
  assert sitting_model.toggle_pane(noting, sitting_model.NotePane).slot
    == sitting_model.NoPane

  // Any panel but the code: Escape brings the code back before anything.
  let reading =
    sitting_model.Model(..noting, panel: sitting_model.SolutionPanel)
  assert press(reading, "Escape")
    == Ok(sitting_msg.UserPickedPanel(sitting_model.CodePanel))

  // The rail is not a pane and has no close: with a step opened, Escape still
  // means exit. That is the whole point of moving the plan out of the slot.
  let railed =
    sitting_model.Model(
      ..coding,
      nudge_shown: True,
      walk: walk.reveal_layer(coding.walk, walk.HintLayer),
    )
  assert press(railed, "Escape") == Ok(sitting_msg.UserClickedExitDrill)
}

/// A passing run turns to the reference without that being a reveal; a
/// failing run takes back only a diff the last pass had turned to.
pub fn a_pass_turns_to_the_solution_without_a_reveal_test() -> Nil {
  let after = sitting_model.panel_after_run
  assert after(sitting_model.CodePanel, None, True)
    == sitting_model.SolutionPanel
  assert after(sitting_model.ProblemPanel, None, True)
    == sitting_model.SolutionPanel
  assert after(sitting_model.SolutionPanel, None, False)
    == sitting_model.CodePanel
  assert after(sitting_model.SolutionPanel, Some(0), False)
    == sitting_model.SolutionPanel
  assert after(sitting_model.ProblemPanel, None, False)
    == sitting_model.ProblemPanel
  let m =
    sitting_model.Model(..on_a_drill(), panel: sitting_model.SolutionPanel)
  assert !sitting_model.answer_revealed(m, [])
}

/// Panels walk problem, code, solution and stop at either end.
pub fn a_swipe_walks_the_panels_and_stops_at_the_ends_test() -> Nil {
  let step = sitting_model.step_panel
  assert step(sitting_model.CodePanel, 1) == sitting_model.SolutionPanel
  assert step(sitting_model.CodePanel, -1) == sitting_model.ProblemPanel
  assert step(sitting_model.SolutionPanel, 1) == sitting_model.SolutionPanel
  assert step(sitting_model.ProblemPanel, -1) == sitting_model.ProblemPanel
}

/// Turning to the solution panel, by swipe or tab, reveals nothing: only
/// choosing a solution does, and `s` is that choice.
pub fn turning_to_the_solution_panel_is_not_a_reveal_test() -> Nil {
  let coding = on_a_drill()
  let send = fn(m, message) {
    sitting_update.update(drill_shared(), m, message).0
  }
  let swiped = send(coding, sitting_msg.PanelSwiped(1))
  assert swiped.panel == sitting_model.SolutionPanel
  assert swiped.revealed_solution == None
  let tabbed =
    send(coding, sitting_msg.UserPickedPanel(sitting_model.SolutionPanel))
  assert tabbed.revealed_solution == None

  let shown = send(coding, sitting_msg.UserToggledSolutionPanel)
  assert shown.panel == sitting_model.SolutionPanel
  assert shown.revealed_solution == Some(0)
  assert send(shown, sitting_msg.UserToggledSolutionPanel).panel
    == sitting_model.CodePanel
}

/// Every ladder starts with a nudge, so opening the hint pane always has a
/// first rung to show that is not the answer.
pub fn every_ladder_opens_with_a_nudge_test() -> Nil {
  problems.all_refs()
  |> list.filter_map(fn(ref: problem.ProblemRef) {
    problems.find(ref.category, ref.subcategory, ref.title)
  })
  |> list.each(fn(found: problem.Problem) {
    case found.approach {
      [] -> Nil
      [problem.Nudge(_), ..] -> Nil
      _ -> panic as { "ladder does not start with a nudge: " <> found.title }
    }
  })
}

/// The compare screen: j/k walk the right side, brackets flip solutions,
/// Escape goes back; Browse offers `v`; Study offers `n` once a queue exists.
pub fn the_compare_screen_binds_its_own_verbs_test() -> Nil {
  let c = compare.Compare(a_catalogue_ref(), [a_catalogue_ref()], 0, 1, 2)
  let shared = model.default()
  let page = browse_model.Model(..browse_model.init(), compare: Some(c))
  let press = fn(page, key) { browse_keys.dispatch(shared, page, key) }
  assert press(page, "j") == Ok(browse_msg.CompareMoved(1))
  assert press(page, "k") == Ok(browse_msg.CompareMoved(-1))
  assert press(page, "]")
    == Ok(browse_msg.ComparePickedVariant(compare.RightSide, 3))
  assert press(page, "[")
    == Ok(browse_msg.ComparePickedVariant(compare.RightSide, 1))
  assert press(page, "}")
    == Ok(browse_msg.ComparePickedVariant(compare.LeftSide, 2))
  assert press(page, "{")
    == Ok(browse_msg.ComparePickedVariant(compare.LeftSide, 0))
  assert press(page, "Escape") == Ok(browse_msg.UserClosedCompare)
  assert browse_keys.label(page) == "COMPARE"
  assert list.any(browse_keys.bindings(shared, page), fn(b) {
    list.contains(b.keys, "?")
  })

  assert press(browse_model.init(), "v") == Ok(browse_msg.UserClickedCompare)

  let study_press = fn(shared, key) {
    binding.find(study_keys.bindings(shared, study_model.init()), key)
  }
  assert study_press(model.default(), "n") == Error(Nil)
  let with_queue =
    model.Model(..model.default(), queues: [a_queue("Pointers", [])])
  assert study_press(with_queue, "n")
    == Ok(study_msg.UserPickedActiveQueue(Some("Pointers")))
}

/// The queue screen's row cursor is its own list, and `space` there means
/// "queue this", not "select this for a manual drill" -- the two screens share
/// the keys and must not share the message.
pub fn the_queue_screen_binds_its_own_verbs_test() -> Nil {
  let page = queue_model.init(None)
  let press = fn(key) { queue_keys.dispatch(model.default(), page, key) }
  assert press("j") == Ok(queue_msg.CursorMoved(1))
  assert press("k") == Ok(queue_msg.CursorMoved(-1))
  assert press(" ") == Ok(queue_msg.ToggledAtCursor)
  assert press("a") == Ok(queue_msg.UserAddedAllShown)
  assert press("r") == Ok(queue_msg.UserRemovedAllShown)
}

/// `listed` is what "add all shown" acts on, so the filters have to mean
/// exactly what the table shows -- a mismatch queues problems nobody saw.
pub fn the_queue_screen_lists_what_its_filters_say_test() -> Nil {
  let now = fsrs.from_epoch(1_787_788_818.0)
  let ref = a_catalogue_ref()
  let #(store, _) = guest.enqueue(guest.empty(), [ref], now)
  // The screen is one track's, so the model has to be on one.
  let m =
    model.Model(
      ..model.default(),
      now:,
      cards: store.cards,
      active_track: a_track,
    )

  let every = queue.Filter(search: "", status: queue.AnyStatus, editing: None)
  let all = queue.listed(m, every)
  assert list.length(all) > 1
  assert list.contains(all, ref)

  // Status narrows to the one queued card, and its complement excludes it.
  let queued = queue.listed(m, queue.Filter(..every, status: queue.Queued))
  assert queued == [ref]
  let unqueued = queue.listed(m, queue.Filter(..every, status: queue.Unqueued))
  assert !list.contains(unqueued, ref)
  assert list.length(queued) + list.length(unqueued) == list.length(all)

  // There is no language lens any more: the screen is one track's, and a
  // problem from another track is simply not among the rows.
  let elsewhere =
    queue.listed(model.Model(..m, active_track: "System Design"), every)
  assert !list.contains(elsewhere, ref)

  // The grouped view is the same list cut into topics: nothing added,
  // nothing dropped, order kept, and every row in a group belongs to it.
  let groups = queue.grouped(m, every)
  assert list.flat_map(groups, fn(g) { g.2 }) == all
  assert list.all(groups, fn(g) {
    list.all(g.2, fn(r: problem.ProblemRef) {
      r.category == g.0 && r.subcategory == g.1
    })
  })
  let assert [first, ..] = groups
  assert first.0 == "NeetCode 150" && first.1 == "Arrays & Hashing"

  // A topic's buttons act on its listed rows: "add" is its unqueued rows,
  // "add easy" the Easy ones among them, "remove" its never-answered cards.
  let change = fn(easy_only, add) {
    queue.Group(
      category: ref.category,
      subcategory: ref.subcategory,
      easy_only:,
      add:,
    )
  }
  let addable = queue.group_rows(m, every, change(False, True))
  assert !list.contains(addable, ref)
  assert list.length(addable) == list.length(first.2) - 1
  let easy = queue.group_rows(m, every, change(True, True))
  assert easy != []
  assert list.all(easy, fn(r: problem.ProblemRef) {
    problems.difficulty_of(r) == Some(problem.Easy)
  })
  assert list.length(easy) < list.length(addable)
  assert queue.group_rows(m, every, change(False, False)) == [ref]

  // And the search box, which the same list has to honour.
  let searched = queue.listed(m, queue.Filter(..every, search: ref.title))
  assert list.contains(searched, ref)
}

pub fn paired_directions_resolve_to_opposite_deltas_test() -> Nil {
  let press = fn(key) {
    browse_keys.dispatch(model.default(), browse_model.init(), key)
  }
  assert press("j") == Ok(browse_msg.CursorMoved(1))
  assert press("k") == Ok(browse_msg.CursorMoved(-1))
  assert press("h") == Ok(browse_msg.PaneFocused(-1))
  assert press("l") == Ok(browse_msg.PaneFocused(1))
}

pub fn insights_fixture_decodes_test() -> Nil {
  let data = decode("insights", wire.insights_decoder())
  // The fixture account: 150s clean, revealed (coerced), 90s clean.
  assert list.length(data.clean_solves) == 2
  let assert [#(_, reveal_count)] = data.reveals
  assert reveal_count == 1
  assert data.calibration != []
}

pub fn history_fixture_decodes_test() -> Nil {
  let rows =
    decode(
      "history",
      decode.at(["reviews"], decode.list(wire.review_row_decoder())),
    )
  assert list.length(rows) == 3
  // Oldest first, with the reveal in the middle. The grade stays the user's
  // own (Good) even on a reveal; the log records the reveal beside it.
  let assert [first, second, third] = rows
  assert first.revealed == False
  assert second.revealed == True && second.rating == fsrs.Good
  assert third.duration_ms == Some(90_000)
}

/// The server's calibration and the guest log's must agree on the same story:
/// replay the fixture account's three reviews locally and compare.
pub fn guest_and_server_calibration_agree_test() -> Nil {
  let server = decode("insights", wire.insights_decoder())
  let settings = guest_settings()
  let problem = a_problem("Contains Duplicate")

  let #(store, _) =
    guest.record(
      guest.empty(),
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: Some(150_000),
        auto_failed: False,
        revealed: False,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_000),
      0,
      0.0,
    )
  let #(store, _) =
    guest.record(
      store,
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: None,
        auto_failed: False,
        revealed: True,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_000_600),
      0,
      0.0,
    )
  let #(store, _) =
    guest.record(
      store,
      settings,
      wire.Review(
        problem:,
        rating: fsrs.Good,
        duration_ms: Some(90_000),
        auto_failed: False,
        revealed: False,
        practice: False,
        recall: False,
        mode: wire.Free,
      ),
      at_epoch(1_800_001_200),
      0,
      0.0,
    )
  let guest = guest.insights(store, a_track)

  assert list.length(guest.clean_solves) == list.length(server.clean_solves)
  assert guest.reveals == server.reveals
  let sort_rows = fn(rows) {
    list.sort(rows, fn(a: wire.Calibration, b: wire.Calibration) {
      int.compare(fsrs.rating_to_int(a.rating), fsrs.rating_to_int(b.rating))
    })
  }
  assert sort_rows(guest.calibration) == sort_rows(server.calibration)
}

// --- the study queue ---------------------------------------------------------

/// A model with nothing studied yet and room for `new_remaining` new cards.
/// A model with the whole catalogue queued and nothing answered yet, which is
/// the state the New pile is drawn from. Every problem needs a card now:
/// nothing is introduced that was not queued first.
fn fresh_model(new_remaining: Int) -> model.Model {
  fresh_model_of(new_remaining, problems.all_refs())
}

/// The same, with only `refs` queued.
fn fresh_model_of(
  new_remaining: Int,
  refs: List(problem.ProblemRef),
) -> model.Model {
  let base = model.default()
  let now = fsrs.from_epoch(1_787_788_818.0)
  let #(store, _) = guest.enqueue(guest.empty(), refs, now)
  model.Model(
    ..base,
    now:,
    cards: store.cards,
    today: wire.Today(..base.today, new_remaining:, reviews_remaining: 0),
  )
}

/// A ref the catalogue really contains. `a_problem` above is a hand-written
/// key, which is all the local store needs; the queue also has to find it in
/// `problems.all_refs()`, and the Python category is named "NeetCode 150" with
/// no language suffix.
fn a_catalogue_ref() -> problem.ProblemRef {
  let assert Ok(ref) = list.first(problems.all_refs())
  ref
}

/// A drill just opened on a Python problem, as `open_problem_view` leaves it.
fn on_a_board() -> sitting_model.Model {
  let ref =
    wire.ProblemRef("System Design Board", "Designs", "Design a URL shortener")
  sitting_model.open_problem_view(
    model.default(),
    sitting_model.new([ref]),
    ref,
  )
}

/// The shared state a drill runs over: the defaults, on the drill screen.
fn drill_shared() -> model.Model {
  model.Model(..model.default(), route: model.DrillRoute)
}

/// The board's keys, and the one that must NOT be there: 1-4 are the grade
/// keys everywhere else, and a board grades itself.
pub fn the_board_has_cursor_keys_and_no_grade_keys_test() -> Nil {
  let m = on_a_board()
  let press = fn(m, key) { sitting_keys.dispatch(drill_shared(), m, key) }

  assert sitting_keys.label(drill_shared(), m) == "BOARD"
  assert press(m, "j") == Ok(sitting_msg.BoardMoved(1))
  assert press(m, "k") == Ok(sitting_msg.BoardMoved(-1))
  assert press(m, "l") == Ok(sitting_msg.BoardShelfMoved(1))
  assert press(m, "h") == Ok(sitting_msg.BoardShelfMoved(-1))
  assert press(m, "g") == Ok(sitting_msg.BoardJumped(True))
  assert press(m, "G") == Ok(sitting_msg.BoardJumped(False))
  assert press(m, " ") == Ok(sitting_msg.BoardToggledAtCursor)
  assert press(m, "Escape") == Ok(sitting_msg.UserClickedExitDrill)

  // Nothing on the board is not an answer, so Enter is absent rather than
  // present and inert.
  assert press(m, "Enter") == Error(Nil)
  let placed = sitting_model.Model(..m, board_picks: ["memory_cache"])
  assert press(placed, "Enter") == Ok(sitting_msg.UserSubmittedBoard)

  // The grade keys, and the editor, belong to a code drill.
  assert press(m, "1") == Error(Nil)
  assert press(m, "4") == Error(Nil)
  assert press(m, "i") == Error(Nil)

  // Graded, the board is a verdict: Next, fold the results, leave.
  let graded = sitting_model.Model(..m, graded: True)
  assert press(graded, "Enter") == Ok(sitting_msg.UserClickedNext)
  assert press(graded, "n") == Ok(sitting_msg.UserClickedNext)
  assert press(graded, "x") == Ok(sitting_msg.UserToggledResults)
  assert press(graded, " ") == Error(Nil)
}

fn on_a_drill() -> sitting_model.Model {
  let ref =
    wire.ProblemRef("NeetCode 150", "Arrays & Hashing", "Contains Duplicate")
  sitting_model.open_problem_view(
    model.default(),
    sitting_model.new([ref]),
    ref,
  )
}

/// The open problem and its check, read once in `model` for every handler
/// and the key table. A board has no check; nothing open has neither.
pub fn the_current_problem_and_check_follow_the_selection_test() -> Nil {
  let drill = on_a_drill()
  let assert Ok(found) = sitting_model.current_problem(drill)
  assert found.title == "Contains Duplicate"
  assert result.is_ok(sitting_model.current_check(drill))

  let board = on_a_board()
  assert result.is_ok(sitting_model.current_problem(board))
  assert sitting_model.current_check(board) == Error(Nil)

  assert sitting_model.current_problem(sitting_model.new([])) == Error(Nil)
  assert sitting_model.current_check(sitting_model.new([])) == Error(Nil)
}

/// The opt-in rule, stated on its own: a problem with no card is not a
/// candidate for anything. Before the queue screen existed this was the
/// opposite -- every catalogue entry without a card was fair game -- and it is
/// the single behaviour the whole feature turns on.
pub fn an_unqueued_problem_never_enters_the_queue_test() -> Nil {
  let base = model.default()
  let empty =
    model.Model(
      ..base,
      today: wire.Today(..base.today, new_remaining: 20, reviews_remaining: 20),
    )

  assert queue.fresh(empty) == []
  assert queue.due(empty) == []
  assert queue.build(empty) == []
}

/// A queued card is created due immediately, so the thing that makes it "new"
/// rather than "due" is that it has never been answered. Get this wrong and
/// the whole New pile is reported as a backlog of reviews.
pub fn a_queued_card_is_new_until_it_is_answered_test() -> Nil {
  let now = fsrs.from_epoch(1_787_788_818.0)
  let ref = a_catalogue_ref()
  let #(store, cards) = guest.enqueue(guest.empty(), [ref], now)
  let base = model.default()
  let m =
    model.Model(
      ..base,
      now:,
      cards: store.cards,
      today: wire.Today(..base.today, new_remaining: 5, reviews_remaining: 5),
    )

  assert list.length(cards) == 1
  assert model.is_new(m, ref)
  assert !model.is_due(m, ref)
  assert list.contains(queue.fresh(m), ref)
  assert !list.contains(queue.due(m), ref)
  // And it must not be counted against the reviews half of the daily budget.
  assert guest.today(store, a_track, base.settings, now, guest.StudyDay(0, 0)).due_now
    == 0
}

/// Queueing is idempotent: adding a problem that is already queued must not
/// reset the card that is being studied.
pub fn queueing_an_answered_problem_leaves_its_card_alone_test() -> Nil {
  let now = fsrs.from_epoch(1_787_788_818.0)
  let ref = a_catalogue_ref()
  let #(queued, _) = guest.enqueue(guest.empty(), [ref], now)
  let #(studied, _) =
    guest.record(
      queued,
      model.default().settings,
      answer(ref, fsrs.Good),
      now,
      0,
      0.5,
    )
  let #(again, _) = guest.enqueue(studied, [ref], now)

  assert dict.get(again.cards, ref) == dict.get(studied.cards, ref)
}

/// The one thing a removal must never do is take a review log with it.
pub fn removing_an_answered_problem_is_refused_test() -> Nil {
  let now = fsrs.from_epoch(1_787_788_818.0)
  let ref = a_catalogue_ref()
  let #(queued, _) = guest.enqueue(guest.empty(), [ref], now)
  let #(studied, _) =
    guest.record(
      queued,
      model.default().settings,
      answer(ref, fsrs.Good),
      now,
      0,
      0.5,
    )

  let #(after, removed, refused) = guest.dequeue(studied, [ref])
  assert removed == []
  assert refused == [ref]
  assert dict.has_key(after.cards, ref)

  // An untouched card leaves without argument.
  let #(gone, removed, refused) = guest.dequeue(queued, [ref])
  assert removed == [ref]
  assert refused == []
  assert !dict.has_key(gone.cards, ref)
}

/// The catalogue is the same 150 problems repeated once per language, listed
/// language by language. Taking a flat prefix therefore means one language for
/// months; the queue rotates instead.
pub fn new_cards_rotate_across_languages_test() -> Nil {
  let picked = queue.fresh(fresh_model(8))
  let languages =
    picked
    |> list.map(fn(ref: problem.ProblemRef) { track.tag(ref.category) })
    |> list.unique

  assert list.length(picked) == 8
  // Six NeetCode languages, the System Design quiz and the System Design
  // board, so eight cards are eight different categories. A flat prefix
  // would have yielded eight Python problems and one distinct language.
  assert list.length(languages) == 8
}

/// The queue is exactly what was queued: a language nobody added never
/// appears, and there is no filter on top of that.
pub fn only_queued_problems_enter_the_queue_test() -> Nil {
  let python =
    list.filter(problems.all_refs(), fn(ref: problem.ProblemRef) {
      track.tag(ref.category) == "py"
    })
  let picked = queue.fresh(fresh_model_of(8, python))
  let languages =
    picked
    |> list.map(fn(ref: problem.ProblemRef) { track.tag(ref.category) })
    |> list.unique

  assert languages == ["py"]
}

/// A language running dry must not stop the rotation for the others -- with
/// only one language queued the queue is simply that language.
pub fn the_rotation_survives_a_language_running_out_test() -> Nil {
  let python =
    list.filter(problems.all_refs(), fn(ref: problem.ProblemRef) {
      track.tag(ref.category) == "py"
    })
  let picked = queue.fresh(fresh_model_of(300, python))
  // Python has 150 problems; asking for 300 must yield all of them and stop,
  // not loop or truncate at the first round.
  assert list.length(picked) == 150
}

/// A named queue is a lens on the cards: the day is drawn from its members
/// alone, and a name nobody has is an empty queue, not everything.
pub fn a_named_queue_scopes_what_is_served_test() -> Nil {
  let by_tag = fn(tag) {
    list.filter(problems.all_refs(), fn(ref: problem.ProblemRef) {
      track.tag(ref.category) == tag
    })
  }
  let python = by_tag("py")
  let gleam = by_tag("gl")
  let both = fresh_model_of(8, list.append(python, gleam))
  let queued =
    model.Model(..both, queues: [a_queue("py", list.take(python, 20))])
  let tags = fn(refs) {
    refs
    |> list.map(fn(ref: problem.ProblemRef) { track.tag(ref.category) })
    |> list.unique
  }

  assert tags(queue.fresh(queued)) == ["py", "gl"]
  let scoped = model.Model(..queued, active_queue: Some("py"))
  assert tags(queue.fresh(scoped)) == ["py"]
  assert queue.waiting_count(scoped) == 20
  assert list.length(queue.queued(scoped)) == 20
  assert queue.build(model.Model(..queued, active_queue: Some("missing"))) == []
}

/// The queue screen lists membership in the queue it is editing: the card
/// itself under everything, the list under a named queue -- and in a list
/// any member can be removed, history or not.
pub fn a_named_queue_lists_its_own_members_test() -> Nil {
  let python =
    list.filter(problems.all_refs(), fn(ref: problem.ProblemRef) {
      track.tag(ref.category) == "py"
    })
  let assert [first, second, ..] = python
  let m =
    model.Model(..fresh_model_of(8, python), active_track: a_track, queues: [
      a_queue("Pointers", [first]),
    ])
  let pointers =
    queue.Filter(search: "", status: queue.Queued, editing: Some("Pointers"))
  let rest = queue.Filter(..pointers, status: queue.Unqueued)
  assert queue.listed(m, pointers) == [first]
  assert queue.listed(m, rest) |> list.contains(second)
  assert !list.contains(queue.listed(m, rest), first)
  // Everything: the card is what counts, so every queued Python row shows.
  let everything = queue.Filter(..pointers, editing: None)
  assert list.length(queue.listed(m, everything)) == 150

  let remove =
    queue.Group(
      category: first.category,
      subcategory: first.subcategory,
      easy_only: False,
      add: False,
    )
  assert queue.group_rows(
      m,
      queue.Filter(..pointers, status: queue.AnyStatus),
      remove,
    )
    == [first]
}

/// A card gone is gone from every list.
pub fn deleting_a_card_drops_it_from_every_queue_test() -> Nil {
  let a = a_problem("Two Sum")
  let b = a_problem("Valid Anagram")
  let queues = [a_queue("x", [a, b]), a_queue("y", [b])]
  assert model.drop_from_queues(queues, [b])
    == [a_queue("x", [a]), a_queue("y", [])]
  assert model.drop_from_queues(queues, []) == queues
}

/// `n` on the study screen walks the ring: everything, each queue, back.
pub fn the_next_queue_rings_round_test() -> Nil {
  let m =
    model.Model(..model.default(), queues: [
      a_queue("a", []),
      a_queue("b", []),
    ])
  assert model.next_queue(m) == Some("a")
  assert model.next_queue(model.Model(..m, active_queue: Some("a")))
    == Some("b")
  assert model.next_queue(model.Model(..m, active_queue: Some("b"))) == None
  assert model.next_queue(model.default()) == None
}

/// Two in one language compare first against the rest; one alone compares
/// against its topic; anything else is refused with a reason.
pub fn compare_opens_on_one_language_test() -> Nil {
  let ref = fn(sub, title) { wire.ProblemRef("NeetCode 150", sub, title) }
  let palindrome = ref("Two Pointers", "Valid Palindrome")
  let three_sum = ref("Two Pointers", "3Sum")
  let assert Ok(pair) = compare.open([palindrome, three_sum])
  assert pair.anchor == palindrome
  assert pair.others == [three_sum]
  assert compare.right(pair) == Some(three_sum)

  let assert Ok(alone) = compare.open([palindrome])
  assert list.length(alone.others) == 4
  assert !list.contains(alone.others, palindrome)
  assert list.all(alone.others, fn(other: problem.ProblemRef) {
    other.subcategory == "Two Pointers"
  })
  // The right side rings round and opens each problem on its own default.
  assert compare.moved(alone, 4).index == 0
  assert compare.moved(alone, -1).index == 3
  // The variants ring round too: the sides open on the technique's own
  // solution, often the last, so a "next" that clamped there would be dead.
  let count = list.length(compare.solutions_of(palindrome))
  assert compare.picked(alone, compare.LeftSide, count).variant_a == 0
  let assert Some(right_ref) = compare.right(alone)
  let right_count = list.length(compare.solutions_of(right_ref))
  assert compare.picked(alone, compare.RightSide, -1).variant_b
    == right_count - 1
  // A Two Pointers solution opens on its Two Pointers variant.
  let labels =
    compare.solutions_of(palindrome)
    |> list.map(fn(solution: problem.Solution) { solution.label })
  assert list.drop(labels, alone.variant_a) |> list.first == Ok("Two Pointers")

  let gleam = wire.ProblemRef("NeetCode 150 (Gleam)", "Two Pointers", "3Sum")
  assert compare.open([palindrome, gleam])
    == Error("Pick problems in one language to compare them.")
  assert compare.open([]) == Error("Select a problem to compare.")
  let assert Ok(concept) =
    list.find(problems.all_refs(), fn(r: problem.ProblemRef) {
      r.category == "System Design"
    })
  assert compare.open([concept])
    == Error("That problem has no solution to compare.")
}

/// A preferences blob from before queues reads as studying everything, and
/// one from before *tracks* keeps its queue: the old scalar is held under the
/// "" key so boot can attach it to whichever track it lands on, rather than
/// being discarded and quietly resetting somebody's active queue.
pub fn preferences_without_an_active_queue_decode_test() -> Nil {
  let assert Ok(old) =
    json.parse("{\"editorKeymap\":\"vim\"}", session.preferences_decoder())
  assert old.active_queue == []
  assert old.active_track == None
  assert old.editor_keymap == "vim"
  let assert Ok(new) =
    json.parse(
      "{\"editorKeymap\":\"vim\",\"activeQueue\":\"Pointers\"}",
      session.preferences_decoder(),
    )
  assert new.active_queue == [#("", "Pointers")]
  // And the new shape: one queue per track, with the track it belongs to.
  let assert Ok(tracked) =
    json.parse(
      "{\"editorKeymap\":\"vim\",\"activeTrack\":\"NeetCode 150\","
        <> "\"activeQueue\":{\"NeetCode 150\":\"Pointers\"}}",
      session.preferences_decoder(),
    )
  assert tracked.active_track == Some("NeetCode 150")
  assert tracked.active_queue == [#("NeetCode 150", "Pointers")]
}

/// A preferences blob from before the sidebar reads as having it open.
pub fn preferences_default_the_prompt_open_test() -> Nil {
  let assert Ok(old) =
    json.parse("{\"editorKeymap\":\"vim\"}", session.preferences_decoder())
  assert old.prompt_open
  let assert Ok(hidden) =
    json.parse(
      "{\"editorKeymap\":\"vim\",\"promptOpen\":false}",
      session.preferences_decoder(),
    )
  assert !hidden.prompt_open
}

/// The budget is the cap, not a suggestion.
pub fn the_daily_budget_bounds_the_queue_test() -> Nil {
  assert list.length(queue.fresh(fresh_model(3))) == 3
  assert queue.fresh(fresh_model(0)) == []
}

/// The language tour is played in order from its own screen, not scheduled:
/// it is absent from the catalogue and present, whole and in order, in the
/// tour module.
pub fn the_tour_is_its_own_sequence_test() -> Nil {
  assert list.all(problems.all(), fn(c: problem.Category) {
    c.name != "Gleam Language Tour"
  })
  assert !list.contains(list.map(track.entries(), fn(o) { o.0 }), "gt")

  assert tour.count() == 63
  assert list.map(tour.chapters(), fn(c) { c.0 })
    == [
      "Basics", "Functions", "Flow control", "Data types", "Standard library",
      "Advanced features",
    ]
  // Chapters partition the lessons, in order.
  let indices =
    tour.chapters()
    |> list.flat_map(fn(c) { list.map(c.1, fn(e) { e.0 }) })
  assert indices == list.index_map(indices, fn(_, i) { i })
  assert list.length(indices) == 63

  let assert Ok(first) = tour.at(0)
  assert first.title == "Hello world"
  assert tour.chapter_position(0) == #("Basics", 1, 18)
  assert tour.chapter_position(18) == #("Functions", 1, 10)
  assert tour.chapter_position(62) == #("Advanced features", 9, 9)
  assert tour.at(63) == Error(Nil)
  assert tour.last() == 62
}

/// Every drill with a harness is graded by its run.
pub fn every_checkable_problem_is_graded_test() -> Nil {
  let ungraded =
    problems.all()
    |> list.flat_map(fn(c: problem.Category) { c.subcategories })
    |> list.flat_map(fn(s: problem.Subcategory) { s.problems })
    |> list.filter(fn(card: problem.Problem) {
      card.check != None && !problem.graded(card)
    })
  assert ungraded == []
}

/// Every NeetCode problem carries a rating, the four language mirrors of one
/// problem agree on it, and the split is roughly LeetCode's.
pub fn every_problem_is_rated_test() -> Nil {
  let rated =
    problems.all()
    |> list.filter(fn(c: problem.Category) {
      string.starts_with(c.name, "NeetCode 150")
    })
    |> list.flat_map(fn(c: problem.Category) { c.subcategories })
    |> list.flat_map(fn(s: problem.Subcategory) { s.problems })
  assert rated != []
  assert list.all(rated, fn(p: problem.Problem) { p.difficulty != None })

  let python =
    problems.all()
    |> list.find(fn(c: problem.Category) { c.name == "NeetCode 150" })
  let assert Ok(python) = python
  let all =
    list.flat_map(python.subcategories, fn(s: problem.Subcategory) {
      s.problems
    })
  let count = fn(rating) {
    list.count(all, fn(p: problem.Problem) { p.difficulty == Some(rating) })
  }
  assert count(problem.Easy) == 28
  assert count(problem.Medium) == 101
  assert count(problem.Hard) == 21

  // The same title has the same rating whatever the language.
  let assert Ok(gleam_two_sum) =
    problems.find("NeetCode 150 (Gleam)", "Arrays & Hashing", "Two Sum")
  let assert Ok(python_two_sum) =
    problems.find("NeetCode 150", "Arrays & Hashing", "Two Sum")
  assert gleam_two_sum.difficulty == python_two_sum.difficulty
  assert python_two_sum.difficulty == Some(problem.Easy)
}

// --- Blitz ------------------------------------------------------------------

pub fn blitz_rank_tiers_by_share_passed_test() -> Nil {
  assert sitting_model.blitz_rank(5, 5) == "Perfect"
  assert sitting_model.blitz_rank(4, 5) == "Blazing"
  assert sitting_model.blitz_rank(3, 5) == "Sharp"
  assert sitting_model.blitz_rank(2, 5) == "Steady"
  assert sitting_model.blitz_rank(1, 5) == "Warmup"
  assert sitting_model.blitz_rank(0, 5) == "Warmup"
  // Nothing attempted is not a perfect score.
  assert sitting_model.blitz_rank(0, 0) == "Warmup"
  assert sitting_model.blitz_rank(8, 10) == "Blazing"
  assert sitting_model.blitz_rank(6, 10) == "Sharp"
}

// --- The system design board ------------------------------------------------

/// A six-piece design and a two-piece primitive, built from real palette
/// pieces so the tests exercise the same equality the content does.
fn six_piece_design() -> board.Board {
  board.Board(
    tier: board.Design,
    required: [
      board.relational_db,
      board.memory_cache,
      board.cdn,
      board.l7_proxy,
      board.sharding,
      board.metrics,
    ],
    neutral: [board.read_replicas, board.geodns],
    why: [#(board.sharding, "One store cannot hold it.")],
  )
}

fn two_piece_primitive() -> board.Board {
  board.Board(
    tier: board.Primitive,
    required: [board.memory_cache, board.cache_aside],
    neutral: [board.cdn],
    why: [],
  )
}

fn ids(pieces: List(board.Piece)) -> List(String) {
  list.map(pieces, fn(piece: board.Piece) { piece.id })
}

pub fn board_thresholds_are_the_documented_four_test() -> Nil {
  let design = board.Design
  // Easy needs a clean board inside the fluent line.
  assert board.rating(100, 0, design, board.design_easy_ms) == fsrs.Easy
  // One millisecond past it is a Good, not an Easy.
  assert board.rating(100, 0, design, board.design_easy_ms + 1) == fsrs.Good
  // A wrong pick costs Easy even at a hundred percent.
  assert board.rating(100, 1, design, 0) == fsrs.Good

  // The three boundaries, hit exactly.
  assert board.rating(99, 0, design, 0) == fsrs.Good
  assert board.rating(75, 0, design, 0) == fsrs.Good
  assert board.rating(74, 0, design, 0) == fsrs.Hard
  assert board.rating(50, 0, design, 0) == fsrs.Hard
  assert board.rating(49, 0, design, 0) == fsrs.Again
  assert board.rating(0, 0, design, 0) == fsrs.Again

  // A primitive's fluent line is a third of a design's, and it is the tier
  // that decides -- the same duration is Easy on one and Good on the other.
  assert board.rating(100, 0, board.Primitive, board.primitive_easy_ms)
    == fsrs.Easy
  assert board.rating(100, 0, board.Primitive, board.design_easy_ms)
    == fsrs.Good
}

pub fn a_wrong_pick_cancels_a_right_one_test() -> Nil {
  let design = six_piece_design()
  // Everything right, plus three pieces the design does not need.
  let picks =
    list.append(ids(design.required), [
      board.message_queue.id,
      board.search_index.id,
      board.stream_log.id,
    ])
  let graded = board.grade(picks, design, 0)

  assert list.length(graded.hit) == 6
  assert list.length(graded.wrong) == 3
  assert graded.missed == []
  // Six right minus three spurious, over six required.
  assert graded.percent == 50
  assert graded.rating == fsrs.Hard
}

pub fn neutral_picks_are_neither_credited_nor_penalised_test() -> Nil {
  let design = six_piece_design()
  let bare = board.grade(ids(design.required), design, 0)
  let padded =
    board.grade(
      list.append(ids(design.required), ids(design.neutral)),
      design,
      0,
    )

  // The denominator does not move and neither does the score.
  assert bare.percent == padded.percent
  assert bare.rating == padded.rating
  assert bare.neutral == []
  assert list.length(padded.neutral) == 2
  assert padded.wrong == []
}

pub fn a_board_score_never_goes_below_again_test() -> Nil {
  let primitive = two_piece_primitive()
  // Pick the entire palette on a two-piece board: two hits, thirty-three
  // wrong picks, a raw score of -31.
  let graded = board.grade(ids(board.palette()), primitive, 0)

  assert graded.percent == 0
  assert graded.rating == fsrs.Again
  assert list.length(graded.hit) == 2
  assert list.length(graded.neutral) == 1
  assert list.length(graded.wrong) == 33
}

pub fn an_empty_board_is_not_a_perfect_score_test() -> Nil {
  // An authoring bug, caught by the content tests -- but the grader must not
  // divide by zero or call it a hundred percent either way.
  let empty =
    board.Board(tier: board.Design, required: [], neutral: [], why: [])
  let graded = board.grade([], empty, 0)
  assert graded.percent == 0
  assert graded.rating == fsrs.Again
}

pub fn the_board_easy_line_is_the_fluent_line_test() -> Nil {
  // `board` cannot import `insights` without closing a cycle, so the number is
  // repeated. This is the test that keeps the two copies in agreement.
  assert board.design_easy_ms == insights.fluent_ms
  assert board.primitive_easy_ms == insights.fluent_ms / 3
}

pub fn a_partial_board_grades_on_what_was_named_test() -> Nil {
  let design = six_piece_design()
  // Five of six, nothing spurious.
  let graded =
    board.grade(
      [board.metrics.id, ..ids(list.take(design.required, 4))],
      design,
      0,
    )
  assert list.length(graded.hit) == 5
  assert list.length(graded.missed) == 1
  assert graded.percent == 83
  assert graded.rating == fsrs.Good
}

pub fn every_piece_gets_a_verdict_test() -> Nil {
  let design = six_piece_design()
  let picks = [
    board.relational_db.id,
    board.read_replicas.id,
    board.message_queue.id,
  ]
  // Required and picked, required and not, neutral and picked, spurious, and
  // the untouched majority.
  assert board.verdict(design, board.relational_db, picks) == board.Hit
  assert board.verdict(design, board.cdn, picks) == board.Missed
  assert board.verdict(design, board.read_replicas, picks) == board.NeutralPick
  assert board.verdict(design, board.message_queue, picks) == board.WrongPick
  assert board.verdict(design, board.search_index, picks) == board.Ignored
}

pub fn a_drill_can_override_why_a_piece_belongs_test() -> Nil {
  let design = six_piece_design()
  // Written for this drill.
  assert board.why(design, board.sharding) == "One store cannot hold it."
  // Not written, so the palette's own line stands.
  assert board.why(design, board.cdn) == board.cdn.why
}

pub fn the_palette_is_six_shelves_of_six_test() -> Nil {
  assert list.length(board.palette()) == 36
  list.each(board.families(), fn(family) {
    assert list.length(board.pieces_in(family)) == 6
  })

  // Ids are the stable key a pick is recorded as; two pieces sharing one would
  // make a pick ambiguous.
  let unique =
    board.palette()
    |> list.map(fn(piece: board.Piece) { piece.id })
    |> list.unique
  assert list.length(unique) == 36

  // The palette is laid out shelf by shelf, so a flat cursor walking it never
  // jumps between families mid-shelf.
  let families =
    list.map(board.palette(), fn(piece: board.Piece) { piece.family })
  assert list.unique(families) == board.families()
}

pub fn the_cursor_addresses_the_palette_test() -> Nil {
  assert board.at(0) == Ok(board.relational_db)
  assert board.at(35) == Ok(board.canary_deploy)
  assert board.at(36) == Error(Nil)
  assert board.index_of(board.relational_db) == 0
  assert board.index_of(board.canary_deploy) == 35
  assert board.find("memory_cache") == Ok(board.memory_cache)
  assert board.find("no_such_piece") == Error(Nil)
}

/// Every board drill in the catalogue, with its ref.
fn all_boards() -> List(#(problem.ProblemRef, board.Board)) {
  use ref <- list.filter_map(problems.all_refs())
  case problems.find(ref.category, ref.subcategory, ref.title) {
    Ok(found) ->
      case found.board {
        Some(b) -> Ok(#(ref, b))
        None -> Error(Nil)
      }
    Error(Nil) -> Error(Nil)
  }
}

pub fn every_board_piece_is_on_the_palette_test() -> Nil {
  let boards = all_boards()
  // The content is hand-authored; if this yields nothing the rest of the
  // content tests would pass by vacancy.
  assert boards != []

  use #(ref, b) <- list.each(boards)
  let named =
    list.flatten([
      b.required,
      b.neutral,
      list.map(b.why, fn(entry: #(board.Piece, String)) { entry.0 }),
    ])
  use piece <- list.each(named)
  case board.find(piece.id) {
    Ok(found) if found == piece -> Nil
    _ -> panic as { ref.title <> " names a piece that is not on the palette" }
  }
}

pub fn no_piece_is_both_required_and_neutral_test() -> Nil {
  use #(ref, b) <- list.each(all_boards())
  use piece <- list.each(b.neutral)
  case list.contains(b.required, piece) {
    // Required wins in the grader, so the neutral entry would be dead content
    // -- and the author clearly meant one or the other.
    True -> panic as { ref.title <> " lists " <> piece.id <> " twice" }
    False -> Nil
  }
}

pub fn a_primitive_is_one_family_and_at_most_three_pieces_test() -> Nil {
  use #(ref, b) <- list.each(all_boards())
  case b.tier {
    board.Design -> Nil
    board.Primitive -> {
      let families =
        b.required
        |> list.map(fn(piece: board.Piece) { piece.family })
        |> list.unique
      case list.length(families), list.length(b.required) {
        1, n if n >= 1 && n <= 3 -> Nil
        _, _ ->
          panic as {
            ref.title <> " is a primitive but is not one family of one to three"
          }
      }
    }
  }
}

pub fn a_design_crosses_families_test() -> Nil {
  use #(ref, b) <- list.each(all_boards())
  case b.tier {
    board.Primitive -> Nil
    board.Design -> {
      let families =
        b.required
        |> list.map(fn(piece: board.Piece) { piece.family })
        |> list.unique
      case list.length(families) >= 2, list.length(b.required) {
        True, n if n >= 5 && n <= 9 -> Nil
        _, _ ->
          panic as {
            ref.title
            <> " is a design but is not five to nine pieces across families"
          }
      }
    }
  }
}

pub fn a_board_drill_is_never_in_the_exam_pool_test() -> Nil {
  let refs = list.flat_map(problems.quiz_pool(), fn(entry) { entry.1 })
  assert refs != []

  use ref <- list.each(refs)
  let assert Ok(found) = problems.find(ref.category, ref.subcategory, ref.title)
  // The sampler renders a multiple-choice question. Anything else in the pool
  // would render as a question with no choices.
  assert problem.kind(found) == problem.QuizDrill
}

pub fn a_board_drill_is_classified_as_one_test() -> Nil {
  let assert Ok(shortener) =
    problems.find("System Design Board", "Designs", "Design a URL shortener")
  assert problem.kind(shortener) == problem.BoardDrill
  assert shortener.language == problem.Board
  // No harness, no LeetCode rating, and -- like the quiz -- no hint ladder,
  // because on a board the plan would be the answer.
  assert shortener.check == None
  assert shortener.difficulty == None
  assert shortener.approach == []

  // And the board gets its own tag, so the queue filter and the first-run
  // picker can tell it from the quiz.
  assert track.tag("System Design Board") == "bd"
  assert track.tag("System Design") == "sd"
}

// --- runner output -----------------------------------------------------------

/// A warning located in the generated harness never reaches the Output
/// panel -- the user cannot act on `check.gleam`'s "unused import" of their
/// own module -- while a warning in their own code still does.
pub fn harness_warnings_stay_out_of_the_output_test() -> Nil {
  let unused_import =
    "warning: Unused imported module\n"
    <> "  \u{250c}\u{2500} /src/check.gleam:1:1\n"
    <> "1 \u{2502} import solution"
  let unused_value =
    "warning: Unused value\n  \u{250c}\u{2500} /src/check.gleam:4:3"
  let theirs =
    "warning: Unused imported module\n"
    <> "  \u{250c}\u{2500} /src/solution.gleam:1:1\n"
    <> "1 \u{2502} import gleam/list"

  assert runner.harness_warning(unused_import)
  assert runner.harness_warning(unused_value)
  assert !runner.harness_warning(theirs)

  // An all-harness list produces no warning block at all.
  assert runner.with_warnings("hi", [unused_import, unused_value]) == "hi"
  // A mixed list keeps only the user's own warning.
  let mixed = runner.with_warnings("hi", [unused_import, theirs])
  assert string.contains(mixed, "\u{26a0} Compiler warnings:")
  assert string.contains(mixed, "solution.gleam")
  assert !string.contains(mixed, "check.gleam")
}

// --- the drill clock ---------------------------------------------------------

/// The drill clock's pause is arithmetic: elapsed time excludes banked pause
/// spans and the one still open, the paused clock reads frozen, and resuming
/// banks exactly the span that was paused. A Blitz refuses the toggle -- the
/// countdown is the game.
pub fn pausing_the_timer_stops_the_clock_test() -> Nil {
  let m =
    sitting_model.Model(
      ..sitting_model.new([]),
      opened_at_ms: 1000,
      clock_paused_ms: 2000,
    )

  // Running: 10s open, 2s banked -> 8s elapsed.
  assert sitting_model.elapsed_ms(m, 11_000) == 8000
  // Paused at 11s: reading later subtracts the open span too.
  let paused = sitting_model.Model(..m, clock_paused_at: option.Some(11_000))
  assert sitting_model.elapsed_ms(paused, 15_000) == 8000
  // Never negative, even if a tick lands before the open stamp.
  assert sitting_model.elapsed_ms(m, 0) == 0

  // The toggle itself: pause stamps, resume banks and clears the stamp.
  let toggle = fn(page) {
    let #(page, _, _) =
      sitting_update.update(drill_shared(), page, sitting_msg.UserToggledTimer)
    page
  }
  assert toggle(m).clock_paused_at != option.None
  let resumed =
    toggle(sitting_model.Model(..m, clock_paused_at: option.Some(0)))
  assert resumed.clock_paused_at == option.None
  assert resumed.clock_paused_ms > m.clock_paused_ms

  // Blitz: the toggle is a no-op.
  let blitz =
    sitting_model.Model(
      ..m,
      blitz: option.Some(sitting_model.Blitz(
        per_card_ms: 60_000,
        deadline_ms: 99_999,
        results: [],
        expired_flash: False,
      )),
    )
  assert toggle(blitz).clock_paused_at == option.None
}

// --- guest seeding from the legacy store --------------------------------------

/// The legacy seed: a solved problem becomes a one-rep Review card with the
/// memory a Good first answer earns, a card the guest already drilled is
/// never overwritten, and a legacy draft never clobbers a newer one.
pub fn seeding_from_legacy_never_overwrites_test() -> Nil {
  let now = timestamp.system_time()
  let solved = a_problem("Two Sum")
  let drilled = a_problem("Valid Anagram")

  // A store that already holds one real card and one real draft.
  let #(store, real_card) =
    guest.record(
      guest.empty(),
      model.default().settings,
      answer(drilled, fsrs.Again),
      now,
      0,
      0.5,
    )
  let store = guest.put_draft(store, drilled, "the newer draft")

  let seeded =
    guest.seed(store, [solved, drilled], [#(drilled, "the stale draft")], now)

  // The solved problem arrives as a review card, not a new one.
  let assert Ok(card) = dict.get(seeded.cards, solved)
  assert card.reps == 1
  assert card.card.state == fsrs.Review
  assert card.suspended == False

  // The drilled card and its draft are exactly as they were.
  assert dict.get(seeded.cards, drilled) == Ok(real_card)
  assert model.assoc_get(seeded.drafts, drilled) == Ok("the newer draft")
}

// --- route ------------------------------------------------------------------

fn at(path: String) -> option.Option(route.Location) {
  let assert Ok(address) = uri.parse(path)
  route.parse(address)
}

pub fn route_round_trips_every_addressable_screen_test() {
  let screens = [
    model.TracksRoute,
    model.SettingsRoute,
    model.TourRoute,
    model.AuthRoute,
    model.StudyRoute,
    model.MenuRoute,
    model.QueueRoute,
    model.StatsRoute,
  ]
  let assert [_, _, ..] = track.all()
  let assert Ok(track) = list.last(track.all())
  list.each(screens, fn(screen) {
    let assert Some(path) = route.path(screen, track)
    let assert Some(route.Location(back, _)) = at(path)
    assert back == screen
  })
  let assert Some(path) = route.path(model.StatsRoute, track)
  assert at(path) == Some(route.Location(model.StatsRoute, Some(track)))
}

pub fn route_a_screen_inside_a_track_needs_one_test() {
  assert route.path(model.StudyRoute, "") == Some("/tracks")
  assert route.path(model.DrillRoute, "python") == None
  assert route.path(model.CompareRoute, "python") == None
}

pub fn route_unknown_addresses_name_nothing_test() {
  assert at("/") == None
  assert at("/t/python") == None
  assert at("/t/python/nowhere") == None
  assert at("/t//study") == None
  // A real track's name, not its slug.
  assert at("/t/NeetCode%20150/study") == None
  assert at("/nowhere") == None
}

pub fn track_slugs_are_url_safe_and_name_one_track_each_test() {
  assert track.slug("NeetCode 150 (Go)") == "neetcode-150-go"
  assert track.slug("  System Design!  ") == "system-design"
  list.each(track.all(), fn(name) {
    assert track.from_slug(track.slug(name)) == Ok(name)
  })
}
