//// The settings page's own state: the import question, the offline cache's
//// size and download progress, and the personal API tokens. The settings
//// themselves are shared.

import gleam/option.{type Option, None}
import wire

/// The scheduler and account knobs the page edits.
pub type Field {
  NewPerDay
  ReviewsPerDay
  DayStartHour
  DesiredRetention
  /// "off" or an hour 0-23, from the reminder select.
  ReminderHour
}

pub type Model {
  Model(
    /// An archive picked for import, waiting on "replace everything?".
    import_pending: Option(wire.Archive),
    /// Bytes the offline runtime cache holds, measured when the page opens.
    cache_bytes: Int,
    /// Runtime files downloaded so far, of the total, while warming.
    warming: Option(#(Int, Int)),
    /// The account's API tokens; None until they load, and for a guest.
    tokens: Option(List(wire.ApiToken)),
    /// The name and scope typed for the next token.
    token_name: String,
    token_scope: wire.TokenScope,
    /// A token just created: its secret is on screen until dismissed, and
    /// never again -- the server keeps only its hash.
    new_token: Option(wire.CreatedApiToken),
  )
}

pub fn init() -> Model {
  Model(
    import_pending: None,
    cache_bytes: 0,
    warming: None,
    tokens: None,
    token_name: "",
    token_scope: wire.ReadOnly,
    new_token: None,
  )
}
