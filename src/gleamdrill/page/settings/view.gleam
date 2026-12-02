//// The scheduler knobs, and the device preferences that sit beside them.
////
//// Two kinds of setting share this screen and they persist differently. The
//// scheduler ones are account data and go through `store`, so they follow you
//// between browsers once you have an account. The keymap and the language
//// filter belong to the device and go to localStorage whatever your mode is.
//// The screen says which is which rather than pretending they are the same.
////
//// Every input commits on blur or Enter (`on_change`, not `on_input`), and
//// saving is immediate: there is no Save button to forget to press, and no
//// draft copy of the settings to keep in sync with the real one.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp.{type Timestamp}
import gleamdrill/model as shared_model
import gleamdrill/page/settings/model.{
  type Model, DayStartHour, DesiredRetention, NewPerDay, ReminderHour,
  ReviewsPerDay,
}
import gleamdrill/page/settings/msg.{
  type Msg, ImportConfirmed, UserChangedKeymap, UserChangedSetting,
  UserChangedTokenName, UserChangedTokenScope, UserClickedCopyToken,
  UserClickedCreateToken, UserClickedDeviceTimezone, UserClickedDismissToken,
  UserClickedExport, UserClickedImport, UserClickedRevokeToken,
  UserClickedWarmCache,
}
import gleamdrill/shared.{type Shared}
import gleamdrill/ui/document.{type Document, Document}
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import wire

pub fn view(shared: Shared, page: Model) -> Document(Msg) {
  let settings = shared.settings

  Document(
    class: "settings-screen",
    header: document.header([html.text("Settings")]),
    storage_warning: False,
    lead: [],
    body: [
      section("Daily limits", "Kept with your account.", [
        number_row(
          "New problems per day",
          "How many unseen problems the queue introduces. These are the "
            <> "expensive ones: a first encounter is read, thought about and "
            <> "typed from nothing.",
          NewPerDay,
          int.to_string(settings.new_per_day),
          "0",
          "100",
          "1",
        ),
        number_row(
          "Reviews per day",
          "The cap on problems already seen. A review here is minutes, not "
            <> "seconds, so this is a time budget wearing a card count.",
          ReviewsPerDay,
          int.to_string(settings.reviews_per_day),
          "0",
          "500",
          "1",
        ),
      ]),

      section(
        "Scheduling",
        "FSRS decides when a problem comes back. These change how it decides.",
        [
          number_row(
            "Target retention",
            "The share of reviews you want to pass. Higher means shorter "
              <> "intervals and more work for the same material; 0.9 is the "
              <> "default and is a good place to stay.",
            DesiredRetention,
            float.to_string(settings.scheduler.desired_retention),
            "0.7",
            "0.99",
            "0.01",
          ),
          number_row(
            "Day starts at",
            "The hour your study day rolls over, in local time. 4am by "
              <> "default, so a late-night session counts toward the day it "
              <> "feels like rather than the one the clock says.",
            DayStartHour,
            int.to_string(shared.account.day_start_hour),
            "0",
            "23",
            "1",
          ),
          timezone_row(shared.account.timezone),
        ],
      ),

      section(
        "Reminders",
        "One plain mail on the days something is due, at the hour you pick "
          <> "in your timezone. Nothing on days with nothing due.",
        [reminder_row(shared)],
      ),

      section("This device", "Kept in this browser, signed in or not.", [
        keymap_row(shared),
        offline_row(page),
      ]),

      section(
        "Your data",
        case shared.mode {
          shared_model.Guest ->
            "Everything this browser holds, as one file. Import it on "
            <> "another device, or keep it as a backup."
          shared_model.Account(_) ->
            "Everything your account holds, as one file. The same file "
            <> "restores into a guest browser, and a guest's file into an account."
        },
        [
          action_row(
            "Export study data",
            "Cards, every review, settings, drafts and notes, as JSON.",
            "Download",
            "settings-export",
            UserClickedExport,
          ),
          action_row(
            "Import study data",
            "Replaces everything here with the file's contents. You are asked "
              <> "first.",
            "Choose file\u{2026}",
            "settings-import",
            UserClickedImport,
          ),
        ],
      ),
      tokens_section(shared, page),
      import_prompt(page),
    ],
  )
}

/// Personal API tokens, for a script or a desktop widget to act for you.
/// Only an account has them: a guest has no server for a token to open.
fn tokens_section(shared: Shared, page: Model) -> Element(Msg) {
  case shared.mode {
    shared_model.Guest -> element.none()
    shared_model.Account(_) ->
      section(
        "API tokens",
        "For a script or a desktop widget to use your account. A read token "
          <> "can look but not change anything; a read+write token can also "
          <> "record reviews. Neither can restore, import or make tokens.",
        list.flatten([
          case page.new_token {
            Some(created) -> [new_token_row(created)]
            None -> []
          },
          [create_token_row(page)],
          list.map(option.unwrap(page.tokens, []), token_row),
        ]),
      )
  }
}

/// The secret, once. Read-only and selectable, in case the clipboard
/// refuses.
fn new_token_row(created: wire.CreatedApiToken) -> Element(Msg) {
  html.div([attribute.class("settings-row settings-new-token")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text("\u{201C}" <> created.token.name <> "\u{201D} is ready"),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text(
          "Copy it now: this is the only time it is shown. Send it as "
          <> "Authorization: Bearer <token>.",
        ),
      ]),
      html.input([
        attribute.class("settings-input settings-token-secret"),
        attribute.type_("text"),
        attribute.readonly(True),
        attribute.value(created.secret),
        attribute.attribute("aria-label", "New API token"),
      ]),
    ]),
    html.div([attribute.class("settings-token-actions")], [
      html.button(
        [
          attribute.class("btn-primary settings-token-copy"),
          attribute.type_("button"),
          event.on_click(UserClickedCopyToken),
        ],
        [html.text("Copy")],
      ),
      html.button(
        [
          attribute.class("btn-secondary"),
          attribute.type_("button"),
          event.on_click(UserClickedDismissToken),
        ],
        [html.text("Done")],
      ),
    ]),
  ])
}

fn create_token_row(page: Model) -> Element(Msg) {
  let scope = wire.token_scope_to_string(page.token_scope)
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text("New token"),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text("Name it after what will use it, so you know what to revoke."),
      ]),
    ]),
    html.div([attribute.class("settings-token-actions")], [
      html.input([
        attribute.class("settings-input settings-token-name"),
        attribute.type_("text"),
        attribute.placeholder("e.g. desktop widget"),
        attribute.attribute("maxlength", "80"),
        attribute.attribute("aria-label", "Token name"),
        attribute.value(page.token_name),
        event.on_input(UserChangedTokenName),
      ]),
      html.select(
        [
          attribute.class("settings-input settings-select settings-token-scope"),
          attribute.attribute("aria-label", "Token scope"),
          event.on_change(UserChangedTokenScope),
        ],
        [
          html.option(
            [attribute.value("read"), attribute.selected(scope == "read")],
            "Read",
          ),
          html.option(
            [attribute.value("write"), attribute.selected(scope == "write")],
            "Read + write",
          ),
        ],
      ),
      html.button(
        [
          attribute.class("btn-secondary settings-token-create"),
          attribute.type_("button"),
          event.on_click(UserClickedCreateToken),
        ],
        [html.text("Create")],
      ),
    ]),
  ])
}

fn token_row(token: wire.ApiToken) -> Element(Msg) {
  let scope = case token.scope {
    wire.ReadOnly -> "Read"
    wire.ReadWrite -> "Read + write"
  }
  html.div([attribute.class("settings-row settings-token")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text(token.name),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text(
          scope
          <> " \u{00B7} made "
          <> day(token.created_at)
          <> " \u{00B7} "
          <> last_used(token.last_used_at),
        ),
      ]),
    ]),
    html.button(
      [
        attribute.class("btn-secondary settings-token-revoke"),
        attribute.type_("button"),
        event.on_click(UserClickedRevokeToken(token.id)),
      ],
      [html.text("Revoke")],
    ),
  ])
}

fn last_used(at: Option(Timestamp)) -> String {
  case at {
    Some(moment) -> "last used " <> day(moment)
    None -> "never used"
  }
}

/// The calendar day, as YYYY-MM-DD in UTC: close enough for "when did I make
/// this", and the same everywhere.
fn day(moment: Timestamp) -> String {
  timestamp.to_rfc3339(moment, calendar.utc_offset) |> string.slice(0, 10)
}

/// The offline cache: how much of the runtimes this browser already holds,
/// and a button to fetch the rest so a sitting works with no network.
fn offline_row(page: Model) -> Element(Msg) {
  let held = case page.cache_bytes {
    0 -> "Nothing cached yet."
    bytes -> megabytes(bytes) <> " cached."
  }
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text("Offline runtimes"),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text(
          "The Gleam compiler and the Python runtime, about 11 MB, so a "
          <> "guest sitting runs with no network. They also fill in as "
          <> "you use them. "
          <> held,
        ),
      ]),
    ]),
    case page.warming {
      Some(#(done, total)) ->
        html.span([attribute.class("settings-progress")], [
          html.text(
            "Downloading\u{2026} "
            <> int.to_string(done)
            <> "/"
            <> int.to_string(total),
          ),
        ])
      None ->
        html.button(
          [
            attribute.class("btn-secondary settings-warm"),
            attribute.type_("button"),
            event.on_click(UserClickedWarmCache),
          ],
          [html.text("Download all")],
        )
    },
  ])
}

fn megabytes(bytes: Int) -> String {
  let tenths = bytes / 100_000
  int.to_string(tenths / 10) <> "." <> int.to_string(tenths % 10) <> " MB"
}

fn action_row(
  label: String,
  help: String,
  button: String,
  class: String,
  msg: Msg,
) -> Element(Msg) {
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [html.text(label)]),
      html.span([attribute.class("settings-help")], [html.text(help)]),
    ]),
    html.button(
      [
        attribute.class("btn-secondary " <> class),
        attribute.type_("button"),
        event.on_click(msg),
      ],
      [html.text(button)],
    ),
  ])
}

/// The "replace everything?" question, over the settings it will change.
/// Same markup as the drill's exit prompt, so it reads and keys the same.
fn import_prompt(page: Model) -> Element(Msg) {
  case page.import_pending {
    None -> element.none()
    Some(archive) ->
      html.div([attribute.class("exit-overlay")], [
        html.div(
          [
            attribute.class("exit-prompt import-prompt"),
            attribute.role("dialog"),
            attribute.attribute("aria-modal", "true"),
            attribute.attribute("aria-labelledby", "import-prompt-title"),
          ],
          [
            html.p(
              [
                attribute.class("exit-prompt-title"),
                attribute.id("import-prompt-title"),
              ],
              [
                html.text(
                  "Replace everything here with this file? It holds "
                  <> int.to_string(list.length(archive.cards))
                  <> " cards and "
                  <> int.to_string(list.length(archive.reviews))
                  <> " reviews. What is here now is gone for good.",
                ),
              ],
            ),
            html.div([attribute.class("exit-prompt-actions")], [
              html.button(
                [
                  attribute.class("btn-primary exit-prompt-leave"),
                  event.on_click(ImportConfirmed(True)),
                ],
                [html.text("Replace")],
              ),
              html.button(
                [
                  attribute.class("btn-secondary exit-prompt-stay"),
                  event.on_click(ImportConfirmed(False)),
                ],
                [html.text("Keep mine")],
              ),
            ]),
          ],
        ),
      ])
  }
}

fn section(
  title: String,
  note: String,
  rows: List(Element(Msg)),
) -> Element(Msg) {
  html.section([attribute.class("settings-section")], [
    html.h2([attribute.class("study-section-title")], [html.text(title)]),
    html.p([attribute.class("settings-section-note")], [html.text(note)]),
    html.div([attribute.class("settings-rows")], rows),
  ])
}

fn number_row(
  label: String,
  help: String,
  field: model.Field,
  value: String,
  min: String,
  max: String,
  step: String,
) -> Element(Msg) {
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [html.text(label)]),
      html.span([attribute.class("settings-help")], [html.text(help)]),
    ]),
    html.input([
      attribute.class("settings-input"),
      attribute.type_("number"),
      attribute.min(min),
      attribute.max(max),
      attribute.step(step),
      attribute.value(value),
      event.on_change(UserChangedSetting(field, _)),
    ]),
  ])
}

/// No IANA list: the server validates against `pg_timezone_names`, and the
/// only case that actually happens is having moved, which the browser already
/// knows the answer to.
fn timezone_row(timezone: String) -> Element(Msg) {
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text("Timezone"),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text(
          "Set when you signed up. Change it if you have moved, or the day "
          <> "will roll over at the wrong hour.",
        ),
      ]),
    ]),
    html.div([attribute.class("settings-timezone")], [
      html.span([attribute.class("settings-timezone-value")], [
        html.text(timezone),
      ]),
      html.button(
        [
          attribute.class("btn-secondary"),
          event.on_click(UserClickedDeviceTimezone),
        ],
        [html.text("Use this device's")],
      ),
    ]),
  ])
}

/// The reminder hour, as a select: off, or any hour of the day. A guest has
/// no address, so the control is shown but disabled with the reason.
fn reminder_row(shared: Shared) -> Element(Msg) {
  let signed_in = case shared.mode {
    shared_model.Account(_) -> True
    shared_model.Guest -> False
  }
  let current = case shared.account.reminder_hour {
    Some(hour) -> int.to_string(hour)
    None -> "off"
  }
  let option = fn(value, label) {
    html.option(
      [attribute.value(value), attribute.selected(value == current)],
      label,
    )
  }
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text("Daily reminder"),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text(case signed_in {
          True -> "Sent to " <> user_email(shared) <> "."
          False -> "Sign in to get reminders: a guest has no address."
        }),
      ]),
    ]),
    html.select(
      [
        attribute.class("settings-input settings-select settings-reminder"),
        attribute.disabled(!signed_in),
        event.on_change(UserChangedSetting(ReminderHour, _)),
      ],
      [
        option("off", "Off"),
        ..list.map(hours, fn(hour) {
          option(int.to_string(hour), hour_label(hour))
        })
      ],
    ),
  ])
}

const hours = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21,
  22, 23,
]

fn user_email(shared: Shared) -> String {
  case shared.user {
    Some(user) -> user.email
    None -> "your address"
  }
}

fn hour_label(hour: Int) -> String {
  case hour {
    0 -> "12 am"
    12 -> "12 pm"
    h if h < 12 -> int.to_string(h) <> " am"
    h -> int.to_string(h - 12) <> " pm"
  }
}

fn keymap_row(shared: Shared) -> Element(Msg) {
  html.div([attribute.class("settings-row")], [
    html.div([attribute.class("settings-label")], [
      html.span([attribute.class("settings-label-text")], [
        html.text("Editor keys"),
      ]),
      html.span([attribute.class("settings-help")], [
        html.text("Also switchable from the drill screen's header."),
      ]),
    ]),
    html.div(
      [attribute.class("keymap-picker")],
      list.map(
        [#("default", "Std"), #("vim", "Vim"), #("emacs", "Emacs")],
        fn(mode) {
          html.button(
            [
              attribute.classes([
                #("keymap-option", True),
                #("active", shared.editor_keymap == mode.0),
              ]),
              event.on_click(UserChangedKeymap(mode.0)),
            ],
            [html.text(mode.1)],
          )
        },
      ),
    ),
  ])
}
