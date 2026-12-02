//// Round-trip tests: for every payload, encoding then decoding must be the
//// identity. Run on both targets (`make wire-test`), because the whole reason
//// this package exists is that the two sides used to disagree.

import fsrs
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import gleeunit/should
import wire

pub fn main() {
  gleeunit.main()
}

/// Encode with the package's own encoder, parse with its own decoder, and
/// expect exactly what went in.
fn round_trip(value: a, to_json: fn(a) -> json.Json, decoder) -> Nil {
  value
  |> to_json
  |> json.to_string
  |> json.parse(using: decoder)
  |> should.equal(Ok(value))
}

// --- the cross-target float trap -------------------------------------------

/// JavaScript's `JSON.stringify` renders a whole float as `1787788818`;
/// Erlang keeps `1787788818.0`. A decoder that only accepts one of those
/// rejects the other side's perfectly good numbers.
pub fn lenient_float_accepts_a_bare_integer_test() {
  json.parse(from: "1787788818", using: wire.lenient_float())
  |> should.equal(Ok(1_787_788_818.0))
}

pub fn lenient_float_accepts_a_decimal_test() {
  json.parse(from: "1787788818.0", using: wire.lenient_float())
  |> should.equal(Ok(1_787_788_818.0))
}

pub fn moment_accepts_either_shape_test() {
  let from_int = json.parse(from: "1787788818", using: wire.moment())
  let from_float = json.parse(from: "1787788818.0", using: wire.moment())
  from_int |> should.equal(from_float)
}

// --- state codes -----------------------------------------------------------

pub fn state_codes_round_trip_test() {
  [fsrs.Learning(0), fsrs.Learning(3), fsrs.Review, fsrs.Relearning(1)]
  |> should.equal(
    [fsrs.Learning(0), fsrs.Learning(3), fsrs.Review, fsrs.Relearning(1)]
    |> list_map(fn(state) {
      wire.state_from(wire.state_code(state), wire.state_step(state))
    }),
  )
}

/// A code the database has never produced still has to yield a card, not a
/// crash: an unshowable card is worse than a rescheduled one.
pub fn unknown_state_code_falls_back_to_learning_test() {
  wire.state_from(99, None) |> should.equal(fsrs.Learning(0))
  wire.state_from(0, Some(2)) |> should.equal(fsrs.Learning(2))
}

// --- ratings ---------------------------------------------------------------

pub fn rating_decoder_accepts_the_four_grades_test() {
  json.parse(from: "1", using: wire.rating_decoder())
  |> should.equal(Ok(fsrs.Again))
  json.parse(from: "4", using: wire.rating_decoder())
  |> should.equal(Ok(fsrs.Easy))
}

/// The server used to send `rating` as a bare Int and the client modelled it
/// as an fsrs.Rating. Now that one type crosses, an out-of-range code has to
/// fail at the boundary rather than downstream.
pub fn rating_decoder_rejects_an_out_of_range_code_test() {
  json.parse(from: "0", using: wire.rating_decoder())
  |> should.be_error
  json.parse(from: "9", using: wire.rating_decoder())
  |> should.be_error
}

// --- payload round trips ---------------------------------------------------

pub fn problem_ref_round_trips_test() {
  round_trip(a_ref(), wire.ref_to_json, wire.ref_decoder())
}

pub fn user_round_trips_test() {
  round_trip(a_user(), wire.user_to_json, wire.user_decoder())
}

pub fn session_round_trips_test() {
  round_trip(
    wire.Session(token: "tok_abc", user: a_user()),
    wire.session_to_json,
    wire.session_decoder(),
  )
}

fn an_api_token(last_used_at) -> wire.ApiToken {
  wire.ApiToken(
    id: "0b6f1c1e-6d0a-4a57-9a51-3d2f0e0c9a11",
    name: "chief",
    scope: wire.ReadOnly,
    created_at: fsrs.from_epoch(1_787_788_818.0),
    last_used_at:,
  )
}

pub fn an_api_token_round_trips_test() {
  round_trip(
    an_api_token(Some(fsrs.from_epoch(1_787_790_000.5))),
    wire.api_token_to_json,
    wire.api_token_decoder(),
  )
  round_trip(
    an_api_token(None),
    wire.api_token_to_json,
    wire.api_token_decoder(),
  )
}

pub fn a_created_api_token_round_trips_test() {
  round_trip(
    wire.CreatedApiToken(secret: "gdt_abc", token: an_api_token(None)),
    wire.created_api_token_to_json,
    wire.created_api_token_decoder(),
  )
}

pub fn an_api_token_request_round_trips_test() {
  round_trip(
    wire.ApiTokenRequest(name: "chief", scope: wire.ReadWrite),
    wire.api_token_request_to_json,
    wire.api_token_request_decoder(),
  )
}

/// An unknown scope is refused, never widened to something that decodes.
pub fn an_unknown_token_scope_is_refused_test() {
  json.parse(
    "{\"name\":\"x\",\"scope\":\"admin\"}",
    wire.api_token_request_decoder(),
  )
  |> should.be_error
}

pub fn a_reviewed_card_round_trips_test() {
  round_trip(a_card(), wire.card_to_json, wire.card_decoder())
}

/// A card that has never been answered carries no memory and no last review,
/// and the nulls have to survive the trip as `None` rather than as zeroes.
pub fn a_fresh_card_round_trips_test() {
  let card =
    wire.CardState(
      ..a_card(),
      card: fsrs.Card(
        state: fsrs.Learning(0),
        memory: None,
        due: fsrs.from_epoch(1_787_788_818.0),
        last_review: None,
      ),
      introduced_at: None,
    )
  round_trip(card, wire.card_to_json, wire.card_decoder())
}

pub fn a_suspended_card_round_trips_test() {
  round_trip(
    wire.CardState(..a_card(), suspended: True),
    wire.card_to_json,
    wire.card_decoder(),
  )
}

pub fn draft_round_trips_test() {
  round_trip(
    #(a_ref(), "def solve(nums):\n    return nums\n"),
    wire.draft_to_json,
    wire.draft_decoder(),
  )
}

pub fn today_round_trips_test() {
  round_trip(a_today(), wire.today_to_json, wire.today_decoder())
}

pub fn default_settings_round_trip_test() {
  round_trip(
    wire.default_settings(),
    wire.settings_to_json,
    wire.settings_decoder(),
  )
}

pub fn customised_settings_round_trip_test() {
  let settings =
    wire.Settings(
      ..wire.default_settings(),
      new_per_day: 3,
      reviews_per_day: 12,
    )
  round_trip(settings, wire.settings_to_json, wire.settings_decoder())
}

pub fn account_settings_round_trip_test() {
  round_trip(
    wire.default_account(),
    wire.account_to_json,
    wire.account_decoder(),
  )
  round_trip(
    wire.AccountSettings(
      day_start_hour: 2,
      timezone: "Europe/Lisbon",
      reminder_hour: Some(8),
    ),
    wire.account_to_json,
    wire.account_decoder(),
  )
}

pub fn track_standing_round_trips_test() {
  round_trip(
    a_standing(),
    wire.track_standing_to_json,
    wire.track_standing_decoder(),
  )
}

/// The one flat blob every settings object was before tracks: both halves
/// read out of it, which is what lets a pre-split file, a pre-split server
/// and a guest's stored settings all be adopted by the same rule.
pub fn a_legacy_settings_blob_splits_in_two_test() {
  let account =
    wire.AccountSettings(
      day_start_hour: 2,
      timezone: "Europe/Lisbon",
      reminder_hour: Some(8),
    )
  let settings =
    wire.Settings(
      ..wire.default_settings(),
      new_per_day: 3,
      reviews_per_day: 12,
    )
  let body = json.to_string(wire.legacy_settings_to_json(account, settings))
  let assert Ok(back) = json.parse(from: body, using: wire.settings_decoder())
  assert back == settings
  let assert Ok(back) = json.parse(from: body, using: wire.account_decoder())
  assert back == account
}

/// Settings saved before reminders existed carry no hour: off, not 422.
pub fn settings_without_a_reminder_hour_default_to_off_test() {
  let body =
    "{\"parameters\":[0.4,0.6,2.4,5.8,4.93,0.94,0.86,0.01,1.49,0.14,0.94,"
    <> "2.18,0.05,0.34,1.26,0.29,2.61],\"desiredRetention\":0.9,"
    <> "\"learningSteps\":[1,10],\"relearningSteps\":[10],"
    <> "\"maximumInterval\":36500,\"enableFuzz\":true,\"newPerDay\":5,"
    <> "\"reviewsPerDay\":100,\"dayStartHour\":4,\"timezone\":\"UTC\"}"
  let assert Ok(account) = json.parse(from: body, using: wire.account_decoder())
  assert account.reminder_hour == None
}

pub fn boot_state_round_trips_test() {
  let state =
    wire.BootState(
      now: fsrs.from_epoch(1_787_788_818.0),
      user: a_user(),
      account: wire.default_account(),
      track: "NeetCode 150 (Go)",
      tracks: [a_standing()],
      settings: wire.default_settings(),
      cards: [a_card()],
      drafts: [#(a_ref(), "draft body")],
      notes: [#(a_ref(), "watch the empty-list case")],
      queues: [a_queue()],
      today: a_today(),
    )
  round_trip(state, wire.boot_state_to_json, wire.boot_state_decoder())
}

/// A server from before the split sends no `account` and no `track`: the
/// account-wide knobs are still inside `settings`, and that is where the new
/// decoder finds them. This is what keeps a browser running the cached
/// previous bundle working across the deploy -- and the reverse, a new client
/// against a server that has not rolled yet.
pub fn a_boot_state_without_an_account_reads_the_legacy_fields_test() {
  let account =
    wire.AccountSettings(
      day_start_hour: 3,
      timezone: "Europe/Lisbon",
      reminder_hour: Some(7),
    )
  let state =
    wire.BootState(
      now: fsrs.from_epoch(1_787_788_818.0),
      user: a_user(),
      account:,
      track: "",
      tracks: [],
      settings: wire.default_settings(),
      cards: [],
      drafts: [],
      notes: [],
      queues: [],
      today: a_today(),
    )
  let body =
    wire.boot_state_to_json(state)
    |> json.to_string
    |> string.replace(
      "\"account\":" <> json.to_string(wire.account_to_json(account)) <> ",",
      "",
    )
    |> string.replace("\"track\":\"\",", "")
    |> string.replace("\"tracks\":[],", "")
  let assert Ok(decoded) =
    json.parse(from: body, using: wire.boot_state_decoder())
  assert decoded.account == account
  assert decoded.track == ""
  assert decoded.tracks == []
  assert decoded.settings == wire.default_settings()
}

/// A boot state from a server that predates queues carries none.
pub fn boot_state_without_queues_decodes_test() {
  let state =
    wire.BootState(
      now: fsrs.from_epoch(1_787_788_818.0),
      user: a_user(),
      account: wire.default_account(),
      track: "NeetCode 150",
      tracks: [],
      settings: wire.default_settings(),
      cards: [],
      drafts: [],
      notes: [],
      queues: [],
      today: a_today(),
    )
  let body =
    wire.boot_state_to_json(state)
    |> json.to_string
    |> string.replace("\"queues\":[],", "")
  let assert Ok(decoded) =
    json.parse(from: body, using: wire.boot_state_decoder())
  assert decoded.queues == []
}

pub fn queue_round_trips_test() {
  round_trip(a_queue(), wire.queue_to_json, wire.queue_decoder())
  round_trip(
    wire.Queue(track: "System Design", name: "empty", problems: []),
    wire.queue_to_json,
    wire.queue_decoder(),
  )
}

/// A queue stored before tracks existed takes its first problem's category,
/// which is the track that problem is in: available, and lossless for any
/// non-empty list. An empty one has nothing to go on and lands inert.
pub fn a_queue_without_a_track_takes_its_first_problems_test() {
  let body =
    a_queue()
    |> wire.queue_to_json
    |> json.to_string
    |> string.replace("\"track\":\"NeetCode 150\",", "")
  let assert Ok(decoded) = json.parse(from: body, using: wire.queue_decoder())
  assert decoded.track == a_ref().category

  let body =
    wire.Queue(track: "NeetCode 150", name: "empty", problems: [])
    |> wire.queue_to_json
    |> json.to_string
    |> string.replace("\"track\":\"NeetCode 150\",", "")
  let assert Ok(decoded) = json.parse(from: body, using: wire.queue_decoder())
  assert decoded.track == ""
}

/// The PUT body and the GET response: the set, wrapped.
pub fn queues_payload_round_trips_test() {
  round_trip(
    [
      a_queue(),
      wire.Queue(track: "NeetCode 150 (Go)", name: "later", problems: [
        a_ref(),
        a_ref(),
      ]),
    ],
    wire.queues_to_json,
    wire.queues_decoder(),
  )
}

pub fn archive_round_trips_test() {
  let archive =
    wire.Archive(
      version: wire.archive_version,
      exported_at: fsrs.from_epoch(1_787_788_818.0),
      account: wire.default_account(),
      tracks: [
        #("NeetCode 150", wire.default_settings()),
        #(
          "NeetCode 150 (Go)",
          wire.Settings(..wire.default_settings(), new_per_day: 2),
        ),
      ],
      cards: [a_card()],
      reviews: [
        #(
          a_ref(),
          wire.ReviewRow(
            at: fsrs.from_epoch(1_787_700_000.0),
            rating: fsrs.Good,
            duration_ms: Some(161_000),
            revealed: False,
            auto_failed: False,
            state_before: 2,
            scheduled_days: 15,
            stability_after: Some(21.4),
            recall: False,
            mode: wire.Free,
          ),
        ),
      ],
      drafts: [#(a_ref(), "draft body")],
      notes: [#(a_ref(), "note body")],
      queues: [a_queue()],
    )
  round_trip(archive, wire.archive_to_json, wire.archive_decoder())
}

/// A version 1 file has no queues and must still restore.
pub fn a_version_1_archive_decodes_without_queues_test() {
  let body =
    "{\"gleamdrill\":1,\"exportedAt\":1787788818.0,"
    <> "\"settings\":"
    <> json.to_string(wire.legacy_settings_to_json(
      wire.default_account(),
      wire.default_settings(),
    ))
    <> ",\"cards\":[],\"reviews\":[]}"
  let assert Ok(archive) = json.parse(from: body, using: wire.archive_decoder())
  assert archive.version == 1
  assert archive.queues == []
}

/// An account whose every track is on the defaults exports no settings at
/// all -- a version 3 file writes nothing rather than N copies of the
/// defaults. That is a valid file, not a broken one.
pub fn an_archive_with_no_settings_at_all_decodes_test() {
  let body =
    "{\"gleamdrill\":3,\"exportedAt\":1787788818.0,"
    <> "\"cards\":[],\"reviews\":[]}"
  let assert Ok(archive) = json.parse(from: body, using: wire.archive_decoder())
  assert archive.tracks == []
  assert archive.account == wire.default_account()
}

/// A file from before tracks had one settings blob and no idea there were
/// tracks, so its per-track half applies to all of them -- the "" key, the
/// same fallback convention the approach code slices use -- and its
/// account-wide half becomes `account`. Nobody's export stops restoring.
pub fn a_version_2_archive_splits_its_settings_test() {
  let account =
    wire.AccountSettings(
      day_start_hour: 3,
      timezone: "Europe/Lisbon",
      reminder_hour: Some(7),
    )
  let settings =
    wire.Settings(
      ..wire.default_settings(),
      new_per_day: 9,
      reviews_per_day: 40,
    )
  let body =
    "{\"gleamdrill\":2,\"exportedAt\":1787788818.0,"
    <> "\"settings\":"
    <> json.to_string(wire.legacy_settings_to_json(account, settings))
    <> ",\"cards\":[],\"reviews\":[]}"
  let assert Ok(archive) = json.parse(from: body, using: wire.archive_decoder())
  assert archive.version == 2
  assert archive.account == account
  assert archive.tracks == [#("", settings)]
}

pub fn undo_outcome_round_trips_test() {
  let restored =
    wire.UndoOutcome(
      now: fsrs.from_epoch(1_787_788_818.0),
      card: Some(a_card()),
      today: a_today(),
    )
  round_trip(restored, wire.undo_outcome_to_json, wire.undo_outcome_decoder())
  let removed = wire.UndoOutcome(..restored, card: None)
  round_trip(removed, wire.undo_outcome_to_json, wire.undo_outcome_decoder())
}

pub fn review_outcome_round_trips_test() {
  let outcome =
    wire.ReviewOutcome(
      now: fsrs.from_epoch(1_787_788_818.0),
      card: a_card(),
      today: a_today(),
    )
  round_trip(
    outcome,
    wire.review_outcome_to_json,
    wire.review_outcome_decoder(),
  )
}

pub fn queue_change_round_trips_test() {
  let change =
    wire.QueueChange(
      now: fsrs.from_epoch(1_787_788_818.0),
      cards: [a_card()],
      removed: [
        wire.ProblemRef(
          category: "NeetCode 150 · Gleam",
          subcategory: "Two Pointers",
          title: "Valid Palindrome",
        ),
      ],
      refused: [a_ref()],
      today: a_today(),
    )
  round_trip(change, wire.queue_change_to_json, wire.queue_change_decoder())
}

/// An add that changed nothing still answers with the same four lists, empty.
/// The client folds the response unconditionally, so an absent key would be a
/// decode failure rather than a no-op.
pub fn an_empty_queue_change_round_trips_test() {
  let change =
    wire.QueueChange(
      now: fsrs.from_epoch(1_787_788_818.0),
      cards: [],
      removed: [],
      refused: [],
      today: a_today(),
    )
  round_trip(change, wire.queue_change_to_json, wire.queue_change_decoder())
}

pub fn stats_round_trips_test() {
  let stats =
    wire.Stats(
      total_reviews: 412,
      mature_reviews: 190,
      mature_correct: 171,
      line_reviews: 37,
      state_counts: [#(1, 12), #(2, 88), #(3, 4)],
      history: [
        wire.DayTally(days_ago: 0, total: 9, correct: 8),
        wire.DayTally(days_ago: 1, total: 14, correct: 14),
      ],
      forecast: [#(0, 9), #(1, 15), #(2, 0)],
      streak_days: 6,
    )
  round_trip(stats, wire.stats_to_json, wire.stats_decoder())
}

/// Empty collections are the shape a brand-new account actually sends, and an
/// encoder that emits `null` instead of `[]` breaks the first render.
pub fn empty_stats_round_trip_test() {
  let stats =
    wire.Stats(
      total_reviews: 0,
      mature_reviews: 0,
      mature_correct: 0,
      line_reviews: 0,
      state_counts: [],
      history: [],
      forecast: [],
      streak_days: 0,
    )
  round_trip(stats, wire.stats_to_json, wire.stats_decoder())
}

pub fn insights_round_trip_test() {
  let insights =
    wire.Insights(
      clean_solves: [
        wire.CleanSolve(
          problem: a_ref(),
          at: fsrs.from_epoch(1_787_700_000.0),
          duration_ms: 161_000,
        ),
      ],
      reveals: [#(a_ref(), 3)],
      calibration: [
        wire.Calibration(rating: fsrs.Again, total: 20, passed: 9),
        wire.Calibration(rating: fsrs.Easy, total: 8, passed: 5),
      ],
    )
  round_trip(insights, wire.insights_to_json, wire.insights_decoder())
}

pub fn review_row_round_trips_test() {
  let row =
    wire.ReviewRow(
      at: fsrs.from_epoch(1_787_700_000.0),
      rating: fsrs.Good,
      duration_ms: Some(161_000),
      revealed: False,
      auto_failed: False,
      state_before: 2,
      scheduled_days: 15,
      stability_after: Some(21.4),
      recall: False,
      mode: wire.Free,
    )
  round_trip(row, wire.review_row_to_json, wire.review_row_decoder())
}

/// An untimed review, and one where the harness failed: both nullable fields
/// at once.
pub fn review_row_without_a_duration_round_trips_test() {
  let row =
    wire.ReviewRow(
      at: fsrs.from_epoch(1_787_700_000.0),
      rating: fsrs.Again,
      duration_ms: None,
      revealed: True,
      auto_failed: True,
      state_before: 1,
      scheduled_days: 0,
      stability_after: None,
      recall: False,
      mode: wire.Free,
    )
  round_trip(row, wire.review_row_to_json, wire.review_row_decoder())
}

pub fn review_round_trips_test() {
  let review =
    wire.Review(
      problem: a_ref(),
      rating: fsrs.Hard,
      duration_ms: Some(240_000),
      auto_failed: False,
      revealed: False,
      practice: False,
      recall: False,
      mode: wire.Free,
    )
  round_trip(review, wire.review_to_json, wire.review_decoder())
}

pub fn practice_review_round_trips_test() {
  let review =
    wire.Review(
      problem: a_ref(),
      rating: fsrs.Easy,
      duration_ms: None,
      auto_failed: False,
      revealed: True,
      practice: True,
      recall: False,
      mode: wire.Free,
    )
  round_trip(review, wire.review_to_json, wire.review_decoder())
}

/// A recall-only review carries no code and no time, just the grade.
pub fn recall_review_round_trips_test() {
  let review =
    wire.Review(
      problem: a_ref(),
      rating: fsrs.Good,
      duration_ms: None,
      auto_failed: False,
      revealed: False,
      practice: False,
      recall: True,
      mode: wire.Free,
    )
  round_trip(review, wire.review_to_json, wire.review_decoder())
}

pub fn recall_review_row_round_trips_test() {
  let row =
    wire.ReviewRow(
      at: fsrs.from_epoch(1_787_700_000.0),
      rating: fsrs.Hard,
      duration_ms: None,
      revealed: False,
      auto_failed: False,
      state_before: 2,
      scheduled_days: 4,
      stability_after: Some(6.0),
      recall: True,
      mode: wire.Free,
    )
  round_trip(row, wire.review_row_to_json, wire.review_row_decoder())
}

/// A Line Drill review: graded like any other, logged as assisted.
pub fn line_review_round_trips_test() {
  let review =
    wire.Review(
      problem: a_ref(),
      rating: fsrs.Good,
      duration_ms: Some(95_000),
      auto_failed: False,
      revealed: True,
      practice: False,
      recall: False,
      mode: wire.Line,
    )
  round_trip(review, wire.review_to_json, wire.review_decoder())
}

pub fn line_review_row_round_trips_test() {
  let row =
    wire.ReviewRow(
      at: fsrs.from_epoch(1_787_700_000.0),
      rating: fsrs.Good,
      duration_ms: Some(95_000),
      revealed: False,
      auto_failed: False,
      state_before: 1,
      scheduled_days: 0,
      stability_after: Some(2.0),
      recall: False,
      mode: wire.Line,
    )
  round_trip(row, wire.review_row_to_json, wire.review_row_decoder())
}

/// Clients and rows from before Line Drill send no mode: they were free.
pub fn review_without_mode_is_free_test() {
  let body =
    "{\"category\":\"c\",\"subcategory\":\"s\",\"title\":\"t\",\"rating\":3}"
  let assert Ok(review) = json.parse(from: body, using: wire.review_decoder())
  review.mode |> should.equal(wire.Free)
  wire.review_mode_from_string("line") |> should.equal(wire.Line)
  wire.review_mode_from_string("anything else") |> should.equal(wire.Free)
}

/// Older clients omit `practice` entirely. It has to default rather than 422,
/// or a stale tab starts failing every submission.
pub fn review_without_practice_defaults_to_false_test() {
  let body =
    "{\"category\":\"c\",\"subcategory\":\"s\",\"title\":\"t\",\"rating\":3,"
    <> "\"durationMs\":null,\"autoFailed\":false,\"revealed\":false}"
  json.parse(from: body, using: wire.review_decoder())
  |> should.equal(
    Ok(wire.Review(
      problem: wire.ProblemRef(category: "c", subcategory: "s", title: "t"),
      rating: fsrs.Good,
      duration_ms: None,
      auto_failed: False,
      revealed: False,
      practice: False,
      recall: False,
      mode: wire.Free,
    )),
  )
}

/// `introducedAt` was added after the first cards were written; a payload
/// without it must still decode.
pub fn card_without_introduced_at_decodes_test() {
  let body =
    "{\"category\":\"c\",\"subcategory\":\"s\",\"title\":\"t\",\"state\":2,"
    <> "\"step\":null,\"stability\":3.5,\"difficulty\":5.1,\"due\":1787788818,"
    <> "\"lastReview\":null,\"reps\":4,\"lapses\":1,\"suspended\":false}"
  json.parse(from: body, using: wire.card_decoder())
  |> should.be_ok
}

// --- fixtures --------------------------------------------------------------

fn a_queue() -> wire.Queue {
  wire.Queue(track: "NeetCode 150", name: "Two Pointers · Go", problems: [
    a_ref(),
  ])
}

fn a_ref() -> wire.ProblemRef {
  wire.ProblemRef(
    category: "NeetCode 150",
    subcategory: "Arrays & Hashing",
    title: "Contains Duplicate",
  )
}

fn a_user() -> wire.User {
  wire.User(id: "0198f0aa-0000-7000-8000-000000000000", email: "a@example.com")
}

fn a_card() -> wire.CardState {
  wire.CardState(
    problem: a_ref(),
    card: fsrs.Card(
      state: fsrs.Review,
      memory: Some(fsrs.Memory(stability: 12.5, difficulty: 5.25)),
      due: fsrs.from_epoch(1_787_788_818.0),
      last_review: Some(fsrs.from_epoch(1_787_700_000.0)),
    ),
    reps: 7,
    lapses: 2,
    suspended: False,
    introduced_at: Some(fsrs.from_epoch(1_780_000_000.0)),
  )
}

fn a_standing() -> wire.TrackStanding {
  wire.TrackStanding(
    track: "NeetCode 150 (Go)",
    settings: wire.Settings(..wire.default_settings(), new_per_day: 2),
    cards: 48,
    due_now: 12,
    introduced_today: 3,
    reviews_today: 9,
  )
}

fn a_today() -> wire.Today {
  wire.Today(
    day_start: fsrs.from_epoch(1_787_760_000.0),
    day_end: fsrs.from_epoch(1_787_846_400.0),
    reviews_done: 9,
    new_introduced: 2,
    reviews_remaining: 91,
    new_remaining: 8,
    due_now: 4,
  )
}

fn list_map(items: List(a), f: fn(a) -> b) -> List(b) {
  case items {
    [] -> []
    [first, ..rest] -> [f(first), ..list_map(rest, f)]
  }
}

// --- server-side runs -------------------------------------------------------

pub fn run_request_round_trips_test() {
  round_trip(
    wire.RunRequest(
      language: "elixir",
      solution: "defmodule Solution do\n  def f(x), do: x\nend\n",
      harness: "[{\"f(1)\", inspect(1), inspect(Solution.f(1))}]",
    ),
    wire.run_request_to_json,
    wire.run_request_decoder(),
  )
}

pub fn run_result_with_cases_round_trips_test() {
  round_trip(
    wire.RunResult(
      cases: [
        wire.CaseResult("f(1)", "1", "1", True),
        wire.CaseResult("f(2)", "2", "3", False),
      ],
      stdout: "hello\n",
      error: None,
    ),
    wire.run_result_to_json,
    wire.run_result_decoder(),
  )
}

pub fn run_result_with_error_round_trips_test() {
  round_trip(
    wire.RunResult(
      cases: [],
      stdout: "",
      error: Some(wire.RunError("compile", Some(3), "syntax error before: ')'")),
    ),
    wire.run_result_to_json,
    wire.run_result_decoder(),
  )
  round_trip(
    wire.RunResult(
      cases: [],
      stdout: "",
      error: Some(wire.RunError("run", None, "Timed out after 8 seconds.")),
    ),
    wire.run_result_to_json,
    wire.run_result_decoder(),
  )
}
