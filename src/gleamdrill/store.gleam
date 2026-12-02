//// Where study data goes: the server when signed in, this browser when not.
////
//// Every function here dispatches on `Model.mode` and produces **the same
//// result either way**, handed to the caller's `to` constructor. That is the
//// whole design: a handler that knows what to do with a
//// `Result(ReviewOutcome, _)` needs no second path for guest mode -- only a
//// different effect behind the same call. Taking the constructor rather
//// than naming a message keeps this module below every page: any page's
//// own message type can receive the result.
////
//// It is also the only module that imports `api`, `local`, `session` and
//// `legacy`: the `update/` handlers reach persistence through here alone.
////
//// Guest effects are synchronous but still dispatch, because a caller that
//// sometimes returns a value and sometimes a message would put the branch
//// back in the update loop, which is what this module exists to remove.

import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp
import gleamdrill/content/problem.{type ProblemRef}
import gleamdrill/domain/guest
import gleamdrill/model.{type Model, Account, Guest}
import gleamdrill/platform/browser
import gleamdrill/store/api
import gleamdrill/store/legacy
import gleamdrill/store/local
import gleamdrill/store/remote
import gleamdrill/store/session
import lustre/effect.{type Effect}
import wire

pub fn load_state(
  m: Model,
  to: fn(Result(wire.BootState, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.fetch_state(base(), token, m.active_track, to)
    Guest -> {
      use dispatch <- effect.from
      // The *whole* store, always. Every `local.save_*` serialises all of
      // `Local`, so a filtered load followed by one debounced draft write
      // would delete every other track's cards. The track narrows what is
      // reported, never what is read.
      let store = local.load()
      // Read, not defaulted. This line used to hardcode the defaults, so a
      // guest's settings survived exactly until the next page load.
      let stored = local.load_stored()
      let now = timestamp.system_time()
      let day = local.current_day(stored.account)
      let settings_for = fn(track) {
        list.key_find(stored.tracks, track)
        |> result.unwrap(wire.default_settings())
      }
      let standings = guest.standings(store, settings_for, now, day)
      // No track asked for means the busiest one, the same rule the server
      // answers a bare request with.
      let track = case m.active_track {
        "" -> busiest(standings)
        chosen -> chosen
      }
      dispatch(
        to(
          Ok(wire.BootState(
            now:,
            // A guest has no account, so there is no email to show. The view
            // branches on `mode`, not on this.
            user: wire.User(id: "", email: ""),
            account: stored.account,
            track:,
            tracks: standings,
            settings: settings_for(track),
            cards: guest.cards_in(store, track),
            drafts: guest.drafts_in(store, track),
            notes: guest.notes_in(store, track),
            queues: guest.queues_in(store, track),
            today: guest.today(store, track, settings_for(track), now, day),
          )),
        ),
      )
    }
  }
}

/// The track with the most cards, ties by name; "" when there are none.
/// Mirrors the server's `default_track`, because a guest who signs up should
/// land where they already were.
fn busiest(standings: List(wire.TrackStanding)) -> String {
  standings
  |> list.sort(fn(a: wire.TrackStanding, b: wire.TrackStanding) {
    case int.compare(b.cards, a.cards) {
      order.Eq -> string.compare(a.track, b.track)
      other -> other
    }
  })
  |> list.first
  |> result.map(fn(standing: wire.TrackStanding) { standing.track })
  |> result.unwrap("")
}

pub fn record_review(
  m: Model,
  review: wire.Review,
  to: fn(Result(wire.ReviewOutcome, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.post_review(base(), token, review, to)
    Guest -> {
      use dispatch <- effect.from
      // The device clock, not a server's. A guest who changes their system
      // time shifts their own due dates; Anki behaves the same way locally.
      let now = timestamp.system_time()
      let day = local.current_day(m.account)
      let store = local.load()

      let #(updated, card) =
        guest.record(store, m.settings, review, now, day.index, fuzz_sample())

      // Cards and history change together on a review, so both are written;
      // a failure in either means progress is not being kept. The drafts
      // are written too, since the review just dropped this problem's.
      let saved = case local.save_cards(updated), local.save_history(updated) {
        Ok(Nil), Ok(Nil) -> {
          let _ = local.save_drafts(updated)
          Ok(Nil)
        }
        _, _ -> Error(Nil)
      }

      dispatch(case saved {
        Error(Nil) -> to(Error(storage_full()))
        Ok(Nil) ->
          to(
            Ok(wire.ReviewOutcome(
              now:,
              card:,
              today: guest.today(updated, m.active_track, m.settings, now, day),
            )),
          )
      })
    }
  }
}

/// Everything the user has, as one archive: fetched from the server, or
/// assembled from the guest store.
pub fn export_archive(
  m: Model,
  to: fn(Result(wire.Archive, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.fetch_export(base(), token, to)
    Guest -> {
      use dispatch <- effect.from
      dispatch(to(
        // The whole account, every track: an archive is the backup.
        Ok({
          let stored = local.load_stored()
          guest.archive(
            local.load(),
            stored.account,
            stored.tracks,
            timestamp.system_time(),
          )
        }),
      ))
    }
  }
}

/// Personal API tokens belong to an account: a guest has no server to
/// call, so these answer a guest with a refusal rather than an empty list.
pub fn load_tokens(
  m: Model,
  to: fn(Result(List(wire.ApiToken), remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.fetch_tokens(base(), token, to)
    Guest -> refuse_guest(to)
  }
}

pub fn create_token(
  m: Model,
  request: wire.ApiTokenRequest,
  to: fn(Result(wire.CreatedApiToken, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.post_token(base(), token, request, to)
    Guest -> refuse_guest(to)
  }
}

pub fn revoke_token(
  m: Model,
  id: String,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.delete_token(base(), token, id, to)
    Guest -> refuse_guest(to)
  }
}

fn refuse_guest(to: fn(Result(value, remote.ApiError)) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  dispatch(to(Error(remote.Rejected("Sign in to use API tokens."))))
}

/// Replaces everything the user has with an archive. The caller reloads
/// the boot state afterwards; nothing here touches the model.
pub fn restore_archive(
  m: Model,
  archive: wire.Archive,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.post_restore(base(), token, archive, to)
    Guest -> {
      use dispatch <- effect.from
      dispatch(
        to(
          case
            local.save_all(
              guest.restore(archive),
              archive.account,
              guest.archive_tracks(archive),
            )
          {
            Ok(Nil) -> Ok(Nil)
            Error(Nil) -> Error(storage_full())
          },
        ),
      )
    }
  }
}

/// Takes back the most recent review. Signed in, the server restores the
/// card from the snapshot it kept; a guest is restored from the snapshot
/// the model kept, and the log loses its newest row.
pub fn undo_review(
  m: Model,
  problem: ProblemRef,
  card_before: Option(wire.CardState),
  to: fn(Result(wire.UndoOutcome, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.delete_review(base(), token, m.active_track, to)
    Guest -> {
      use dispatch <- effect.from
      let now = timestamp.system_time()
      let day = local.current_day(m.account)
      let store = local.load()
      let result = {
        use updated <- result.try(
          guest.unrecord(store, problem, card_before, day.index)
          |> result.replace_error(remote.Rejected(
            "The latest review is not the one to undo.",
          )),
        )
        case local.save_cards(updated), local.save_history(updated) {
          Ok(Nil), Ok(Nil) ->
            Ok(wire.UndoOutcome(
              now:,
              card: card_before,
              today: guest.today(updated, m.active_track, m.settings, now, day),
            ))
          _, _ -> Error(storage_full())
        }
      }
      dispatch(to(result))
    }
  }
}

/// Parks or resumes one card, producing the same {now, card, today} fold a
/// review does. Guest failures surface like any other failed write.
pub fn set_suspended(
  m: Model,
  problem: ProblemRef,
  suspended: Bool,
  to: fn(Result(wire.ReviewOutcome, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.patch_card(base(), token, problem, suspended, to)
    Guest -> {
      use dispatch <- effect.from
      let now = timestamp.system_time()
      let day = local.current_day(m.account)
      let store = local.load()
      dispatch(case guest.set_suspended(store, problem, suspended) {
        Error(Nil) ->
          to(
            Error(remote.Rejected(
              "That problem has no scheduled card to suspend.",
            )),
          )
        Ok(#(updated, card)) ->
          case local.save_cards(updated) {
            Error(Nil) -> to(Error(storage_full()))
            Ok(Nil) ->
              to(
                Ok(wire.ReviewOutcome(
                  now:,
                  card:,
                  today: guest.today(
                    updated,
                    m.active_track,
                    m.settings,
                    now,
                    day,
                  ),
                )),
              )
          }
      })
    }
  }
}

/// Puts problems into the study queue, or takes them out.
///
/// Both produce the same `QueueChanged` fold whichever store is behind them,
/// and both are bulk: adding a topic is one call, so a half-applied selection
/// is not a state the update loop has to think about.
pub fn add_to_queue(
  m: Model,
  problems: List(ProblemRef),
  to: fn(Result(wire.QueueChange, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.post_cards(base(), token, problems, to)
    Guest -> {
      use dispatch <- effect.from
      let now = timestamp.system_time()
      let day = local.current_day(m.account)
      let #(updated, cards) = guest.enqueue(local.load(), problems, now)
      dispatch(case local.save_cards(updated) {
        Error(Nil) -> to(Error(storage_full()))
        Ok(Nil) ->
          to(
            Ok(wire.QueueChange(
              now:,
              cards:,
              removed: [],
              refused: [],
              today: guest.today(updated, m.active_track, m.settings, now, day),
            )),
          )
      })
    }
  }
}

pub fn remove_from_queue(
  m: Model,
  problems: List(ProblemRef),
  to: fn(Result(wire.QueueChange, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.delete_cards(base(), token, problems, to)
    Guest -> {
      use dispatch <- effect.from
      let now = timestamp.system_time()
      let day = local.current_day(m.account)
      let #(updated, removed, refused) = guest.dequeue(local.load(), problems)
      dispatch(case local.save_cards(updated) {
        Error(Nil) -> to(Error(storage_full()))
        Ok(Nil) ->
          to(
            Ok(wire.QueueChange(
              now:,
              cards: [],
              removed:,
              refused:,
              today: guest.today(updated, m.active_track, m.settings, now, day),
            )),
          )
      })
    }
  }
}

/// Drops a draft with no review to hang it on: a Blitz card that ran out
/// of time is a miss, not work in progress.
pub fn delete_draft(
  m: Model,
  problem: ProblemRef,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.delete_draft(base(), token, problem, to)
    Guest -> {
      use dispatch <- effect.from
      let store = local.load()
      let updated =
        guest.Local(..store, drafts: guest.drop_draft(store.drafts, problem))
      dispatch(
        to(case local.save_drafts(updated) {
          Ok(Nil) -> Ok(Nil)
          Error(_) -> Error(storage_full())
        }),
      )
    }
  }
}

pub fn save_draft(
  m: Model,
  problem: ProblemRef,
  body: String,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.put_draft(base(), token, problem, body, to)
    Guest -> {
      use dispatch <- effect.from
      let updated = guest.put_draft(local.load(), problem, body)
      dispatch(
        to(case local.save_drafts(updated) {
          Ok(Nil) -> Ok(Nil)
          Error(Nil) -> Error(storage_full())
        }),
      )
    }
  }
}

pub fn save_note(
  m: Model,
  problem: ProblemRef,
  body: String,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.put_note(base(), token, problem, body, to)
    Guest -> {
      use dispatch <- effect.from
      let updated = guest.put_note(local.load(), problem, body)
      dispatch(
        to(case local.save_notes(updated) {
          Ok(Nil) -> Ok(Nil)
          Error(Nil) -> Error(storage_full())
        }),
      )
    }
  }
}

/// Persist the named queues. `m.queues` is only the active track's list, so
/// the guest branch must splice it in beside the other tracks' queues --
/// replacing the whole stored list with it would delete theirs, the exact
/// mistake `write_queues`' unscoped delete made on the server.
pub fn save_queues(
  m: Model,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) ->
      api.put_queues(base(), token, m.active_track, m.queues, to)
    Guest -> {
      use dispatch <- effect.from
      let stored = local.load()
      let updated =
        guest.Local(
          ..stored,
          queues: spliced_queues(stored.queues, m.active_track, m.queues),
        )
      dispatch(
        to(case local.save_queues(updated) {
          Ok(Nil) -> Ok(Nil)
          Error(Nil) -> Error(storage_full())
        }),
      )
    }
  }
}

/// The splice itself, pure so a test can pin it: every other track's stored
/// queues survive untouched, and the active track's list is replaced whole.
pub fn spliced_queues(
  stored: List(wire.Queue),
  track: String,
  queues: List(wire.Queue),
) -> List(wire.Queue) {
  list.append(
    list.filter(stored, fn(queue: wire.Queue) { queue.track != track }),
    queues,
  )
}

/// Persist the scheduler settings. Same shape as `save_draft`, with one
/// difference worth naming: the server answers with the settings it stored, so
/// the guest branch has to dispatch what it just wrote rather than `Nil`.
pub fn save_settings(
  m: Model,
  profile: wire.Profile,
  to: fn(Result(wire.Profile, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) ->
      api.put_settings(base(), token, m.active_track, profile, to)
    Guest -> {
      use dispatch <- effect.from
      dispatch(
        to(case local.save_settings(m.active_track, profile) {
          Ok(Nil) -> Ok(profile)
          Error(Nil) -> Error(storage_full())
        }),
      )
    }
  }
}

pub fn load_insights(
  m: Model,
  to: fn(Result(wire.Insights, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.fetch_insights(base(), token, m.active_track, to)
    Guest -> {
      use dispatch <- effect.from
      dispatch(to(Ok(guest.insights(local.load(), m.active_track))))
    }
  }
}

pub fn load_history(
  m: Model,
  problem: ProblemRef,
  to: fn(Result(List(wire.ReviewRow), remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.fetch_history(base(), token, problem, to)
    Guest -> {
      use dispatch <- effect.from
      dispatch(to(Ok(guest.history_of(local.load(), problem))))
    }
  }
}

pub fn load_stats(
  m: Model,
  to: fn(Result(wire.Stats, remote.ApiError)) -> msg,
) -> Effect(msg) {
  case m.mode {
    Account(token) -> api.fetch_stats(base(), token, m.active_track, to)
    Guest -> {
      use dispatch <- effect.from
      let now = timestamp.system_time()
      dispatch(
        to(
          Ok(guest.stats(
            local.load(),
            m.active_track,
            now,
            local.current_day(m.account),
          )),
        ),
      )
    }
  }
}

/// Hands whatever this browser holds to a freshly created account, then wipes
/// it so signing out later cannot resurrect a stale copy.
///
/// Legacy pre-account state and guest state go up in the same request: the
/// server keeps whichever card already exists, and guest cards are written
/// first so real scheduling wins over the flat legacy seed.
pub fn upgrade(
  token: String,
  solved: List(ProblemRef),
  handler: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  let store = local.load()
  api.import_legacy(
    base(),
    token,
    solved,
    dict.values(store.cards),
    store.drafts,
    store.notes,
    store.queues,
    handler,
  )
}

pub fn clear_guest() -> Effect(msg) {
  use _dispatch <- effect.from
  local.clear()
}

// --- the session, the device and the legacy blob -----------------------------
//
// Thin doors, not modes: nothing below branches on `Model.mode`. They exist
// so update modules and the entrypoint reach api, session, legacy and local
// through this one module -- the import gate the reorg promised.

pub fn login(
  email: String,
  password: String,
  to: fn(Result(wire.Session, remote.ApiError)) -> msg,
) -> Effect(msg) {
  api.login(base(), email, password, to)
}

/// Sign-up carries the device timezone, so the server's study day starts
/// where the user is, not at UTC midnight.
pub fn signup(
  email: String,
  password: String,
  to: fn(Result(wire.Session, remote.ApiError)) -> msg,
) -> Effect(msg) {
  api.signup(base(), email, password, browser.time_zone(), to)
}

pub fn log_out(
  token: String,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  api.logout(base(), token, to)
}

pub fn save_token(token: String) -> Effect(msg) {
  session.save_token(token)
}

pub fn clear_token() -> Effect(msg) {
  session.clear_token()
}

pub fn load_token() -> Option(String) {
  session.load_token()
}

pub fn load_preferences() -> session.Preferences {
  session.load_preferences()
}

pub fn migrate_storage_keys() -> Nil {
  session.migrate_storage_keys()
}

/// Persist the settings that belong to this browser rather than the account.
/// Written whole every time, so every caller must pass a model that already
/// holds the change it wants saved.
pub fn save_device_preferences(m: Model) -> Effect(msg) {
  session.save_preferences(session.Preferences(
    editor_keymap: m.editor_keymap,
    editor_height: m.editor_height,
    prompt_open: m.prompt_open,
    tour_lesson: m.tour_lesson,
    active_track: case m.active_track {
      "" -> None
      name -> Some(name)
    },
    // The model holds the active track's queue; the rest of the map is left
    // exactly as it was, so switching away does not forget where you were in
    // the track you came from.
    active_queue: model.remembered_queues(m),
  ))
}

pub fn legacy_pending() -> Option(legacy.Legacy) {
  legacy.pending()
}

pub fn legacy_is_empty(old: legacy.Legacy) -> Bool {
  legacy.is_empty(old)
}

pub fn mark_legacy_imported() -> Effect(msg) {
  legacy.mark_imported()
}

/// The account-side legacy import: solved refs and drafts straight up, with
/// none of the guest store's cards, notes or queues.
pub fn import_legacy(
  token: String,
  old: legacy.Legacy,
  to: fn(Result(Nil, remote.ApiError)) -> msg,
) -> Effect(msg) {
  api.import_legacy(base(), token, old.solved, [], old.drafts, [], [], to)
}

/// The guest-side adoption: the pre-account blob seeds the guest store in
/// this browser, nothing goes to any server.
pub fn adopt_legacy_locally(old: legacy.Legacy) -> Effect(msg) {
  use _dispatch <- effect.from
  local.seed_from_legacy(old.solved, old.drafts)
  Nil
}

/// True when this browser holds guest progress worth migrating.
pub fn guest_has_data() -> Bool {
  local.has_data()
}

/// Whether the stronger upgrade prompt is owed, from the stored thresholds
/// and the shown-once flag.
pub fn upgrade_prompt_state(
  account: wire.AccountSettings,
) -> model.UpgradePrompt {
  local.prompt_state(local.current_day(account))
}

pub fn dismiss_upgrade_prompt() -> Effect(msg) {
  use _dispatch <- effect.from
  let _ = local.dismiss_prompt()
  Nil
}

/// One remote run posted to the server. Not mode-dispatched -- the caller
/// already knows only an account can run server-side languages.
pub fn post_run(
  token: String,
  request: wire.RunRequest,
  to: fn(Result(wire.RunResult, remote.ApiError)) -> msg,
) -> Effect(msg) {
  api.post_run(base(), token, request, to)
}

/// The scheduler takes its fuzz sample as an argument so it can stay pure.
/// Signed in, the server draws it from a CSPRNG; here it is `Math.random`,
/// which is ample for scattering review dates.
fn fuzz_sample() -> Float {
  int.to_float(browser.random_int(1_000_000)) /. 1_000_000.0
}

fn storage_full() -> remote.ApiError {
  remote.Rejected(
    "This browser's storage is full, so your progress was not saved.",
  )
}

fn base() -> String {
  browser.api_base()
}
