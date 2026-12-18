//// Every key the terminal app answers to, by context, with the words the
//// footer, the pane borders and the `?` overlay show for it.
////
//// One table feeds all of them. `app.keypressed` resolves a key to an
//// `Action` here and `app.perform` runs it; `view` draws its hints and its
//// help from the same rows. So a key that works is listed, and a key that
//// is listed works.

import gleam/int
import gleam/list
import gleam/result
import gleamdrill/ui/tmux/command.{type Command}
import gleamdrill/ui/tmux/prefix
import gleamdrill_tui/keys

// --- the types --------------------------------------------------------------------

pub type Motion {
  Down
  Up
  Top
  Bottom
  PageDown
  PageUp
}

/// One thing a key can do. `app.perform` has an arm for each.
pub type Action {
  /// The prefix key: the next key is the prefix table's.
  Arm
  Disarm
  /// The prefix twice: the key goes on to whatever is under it.
  PassPrefix
  Quit
  Run(Command)
  OpenHelp
  /// A window's number without the prefix: say how it's done.
  WindowHint(Int)
  /// The cursor of a list, or the scroll of a pane.
  Move(Motion)

  PromptCancel
  PromptSubmit
  PromptComplete
  PromptOlder
  PromptNewer
  PromptErase

  LoginCancel
  LoginSwitch
  LoginSubmit
  LoginErase

  ChooserPick
  ChooserNumber(Int)
  ChooserClose

  StartSitting
  StarterSet
  StudyMore

  FilterOpen
  FilterClose
  FilterErase
  FilterClear
  PractiseShown
  Add
  AddAll

  PractiseQueued
  Remove

  Reload

  SignIn
  SignOut
  NewPerDay(Int)
  NoNewLimit
  ReviewsPerDay(Int)

  FinishSitting
  EndWaiting
  LeaveDrill
  EditorClose
  EditorSolution
  EditorRun
  EditExternal
  EditBuiltIn
  RunCheck
  ToggleSolution
  ShowAnswer
  StepSolution(Int)
  Skip
  Answer(Int)
  /// A drill is done: the 0-10 rating comes up, and its rating is the grade.
  OpenRating
  /// The drill's rating, 0 to 10, given at once.
  RateDrill(Int)
  /// The drill's rating picker, one along (`-1` left, `1` right).
  MoveDrillPick(Int)
  /// The drill's rating, as the picker stands.
  ConfirmDrillPick
  /// Back to the drill from its rating, nothing graded.
  CloseRating
  NextPane
  PickPane(Int)
  /// Folds the prompt away to a strip, or opens it again.
  TogglePrompt
  /// Asks the coach now.
  CoachAsk
  /// Mutes the coach's own hints, or lets them back.
  CoachMute
  /// The coach's strip shows an earlier hint.
  CoachBack
  /// The next page of a reply too long for the strip.
  CoachMore
  /// Opens the talk box: a line to type to the coach, any time.
  CoachTalk
  /// The talk box: send what was typed (empty: close it), close it, or
  /// scroll what was said.
  TalkSend
  TalkClose
  TalkScroll(Int)

  /// The concepts list: open, start the one under the cursor, close.
  OpenConcepts
  StartConcept
  CloseConcepts
  /// The concepts list: show the next group.
  NextGroup
  /// A concept session: the question is over (it is rated next, unless it
  /// had no run), then on to the next step.
  NextStep
  /// The rating that ends a question of a concept session, 0 to 10: how
  /// well it is understood now.
  RateQuestion(Int)
  /// The rating screen's bar picker: one along (`-1` left, `1` right).
  MovePick(Int)
  /// The rating screen: rate as the picker stands.
  ConfirmPick
  /// The help level, one up or down, for this question only.
  NudgeHelp(Int)
  /// The rating screen's way out: the question is logged unrated.
  SkipRating
  /// `esc` on a concept step: ask whether to end the session.
  LeaveSession
  /// A follow-up: ask for the one kept for asking (`f`), take the one
  /// offered, or decline it and go on.
  FollowUpAsk
  FollowUpTake
  FollowUpDecline
  /// End the session now: the card is reviewed from the rated questions
  /// (with none rated, it only leaves, and waits to be resumed).
  EndSession
  /// Not leaving after all.
  KeepSession
  /// The check for understanding: send what was typed (empty: done), end it
  /// and open the code, or skip it.
  ChatSubmit
  ChatEnd
  ChatSkip
  /// The chat before the code: on or off in concept sessions (True) or on
  /// every other drill (False).
  ToggleChat(concepts: Bool)
}

/// Where a row's hint is drawn. Its help is in the `?` overlay whenever it
/// has any.
pub type Place {
  /// The status line.
  Footer
  /// The bottom border of the panel the keys act on.
  Border
  Unlisted
}

/// One line of help: the keys as written (`j/k`), what they do in a word or
/// two (`hint`) and in a sentence (`help`), and each key with its action. A
/// row with no keys documents keys a text field handles itself.
pub type Row {
  Row(
    label: String,
    hint: String,
    help: String,
    place: Place,
    keys: List(#(String, Action)),
  )
}

pub type Group {
  Group(title: String, rows: List(Row))
}

/// What has the keys. Each has one layer of rows, so a key means one thing.
pub type Context {
  Prompt
  Prefixed
  LoginForm
  LoginBusy
  ChooserList
  HelpOverlay
  StudyList
  BrowseList
  BrowseFilter
  QueueList
  StatsPage
  TourPage
  SettingsPage(signed_in: Bool)
  /// The concepts list over the page.
  ConceptList
  /// The drill window with no sitting in it.
  DrillEmpty
  DrillDone
  DrillWaiting
  /// The built-in editor is typing.
  DrillEditor
  /// A solution is up over the built-in editor, which waits behind it.
  DrillSolutionOverEditor(has_check: Bool)
  /// The built-in editor is open and another pane has the focus.
  DrillEditorAside
  /// The editor in the code pane (`$EDITOR` on a terminal of its own) has
  /// the keys: all of them but the prefix.
  DrillTerminal
  /// The panes are numbered: the next digit picks one.
  DrillNumbered
  DrillCode(has_check: Bool, revealed: Bool)
  DrillQuiz
  /// A step of a concept session: a drill with code, no grades.
  DrillStep(revealed: Bool)
  /// The check for understanding before a drill's code: a line to type.
  DrillChat
  /// The talk box, open over the drill: a line to type to the coach.
  DrillTalk
  /// A concept session's question is over: how well is it understood now?
  ConceptRate
  /// A drill of a track is done: how well was it known? The grade.
  DrillRate
  /// Leaving a concept session: end it and save, or keep going?
  ConceptLeave
  /// A follow-up is offered on a concept step: take it, or go on.
  FollowUpOffer
}

/// What a key outside the layer does.
pub type Fallback {
  Ignore
  /// It is typed into the field.
  TypeText
  /// It closes the overlay.
  Dismiss
  /// It is the page's, as if no prefix had come before it.
  ToPage
  /// It closes the built-in editor, then is the drill's.
  CloseEditorFirst
  /// It takes the numbers off the panes.
  Unnumber
}

/// One of each, for the tests.
pub fn all() -> List(Context) {
  [
    Prompt,
    Prefixed,
    LoginForm,
    LoginBusy,
    ChooserList,
    HelpOverlay,
    StudyList,
    BrowseList,
    BrowseFilter,
    QueueList,
    StatsPage,
    TourPage,
    SettingsPage(False),
    SettingsPage(True),
    DrillEmpty,
    DrillDone,
    DrillWaiting,
    DrillEditor,
    DrillSolutionOverEditor(True),
    DrillEditorAside,
    DrillTerminal,
    DrillNumbered,
    DrillCode(True, False),
    DrillCode(True, True),
    DrillCode(False, False),
    DrillQuiz,
    ConceptList,
    DrillStep(False),
    DrillStep(True),
    DrillChat,
    DrillTalk,
    ConceptRate,
    DrillRate,
    ConceptLeave,
    FollowUpOffer,
  ]
}

// --- reading the table ------------------------------------------------------------

/// A context's rows: its own, then the ones every context has.
pub fn rows(ctx: Context, prefix_key: String) -> List(Row) {
  list.append(layer(ctx, prefix_key), global(ctx, prefix_key))
}

/// What `raw` does in `ctx`. The keys every context has come first, as
/// nothing may take the prefix or Ctrl-C from them.
pub fn resolve(
  ctx: Context,
  prefix_key: String,
  raw: String,
) -> Result(Action, Nil) {
  find(global(ctx, prefix_key), raw)
  |> result.lazy_or(fn() { resolve_local(ctx, prefix_key, raw) })
}

/// What `raw` does in `ctx`'s own layer, with the prefix and Ctrl-C left out:
/// for a key the prefix passes on.
pub fn resolve_local(
  ctx: Context,
  prefix_key: String,
  raw: String,
) -> Result(Action, Nil) {
  find(layer(ctx, prefix_key), raw)
}

fn find(from: List(Row), raw: String) -> Result(Action, Nil) {
  list.find_map(from, fn(row) { list.key_find(row.keys, raw) })
}

pub fn fallback(ctx: Context) -> Fallback {
  case ctx {
    Prompt
    | LoginForm
    | BrowseFilter
    | DrillEditor
    | DrillTerminal
    | DrillChat
    | DrillTalk -> TypeText
    HelpOverlay -> Dismiss
    Prefixed -> ToPage
    DrillSolutionOverEditor(_) | DrillEditorAside -> CloseEditorFirst
    DrillNumbered -> Unnumber
    LoginBusy
    | ChooserList
    | StudyList
    | BrowseList
    | QueueList
    | StatsPage
    | TourPage
    | SettingsPage(_)
    | DrillEmpty
    | DrillDone
    | DrillWaiting
    | DrillCode(_, _)
    | DrillQuiz
    | ConceptList
    | DrillStep(_)
    | ConceptRate
    | DrillRate
    | ConceptLeave
    | FollowUpOffer -> Ignore
  }
}

/// The rows to hint at in one place, in the order to show them.
pub fn hints(ctx: Context, prefix_key: String, place: Place) -> List(Row) {
  // Over the editor, the rest of the drill's keys still work (they close
  // the editor first), so the way to the rating is still worth showing.
  let from = case ctx, place {
    DrillSolutionOverEditor(has_check), Footer -> DrillCode(has_check, True)
    _, _ -> ctx
  }
  rows(from, prefix_key)
  |> list.filter(fn(row) { row.place == place && row.hint != "" })
}

/// The `?` overlay: this context's keys, then what the prefix does.
pub fn help(ctx: Context, prefix_key: String) -> List(Group) {
  let listed = list.filter(_, fn(row: Row) { row.help != "" })
  let then = " · " <> keys.tmux_name(prefix_key) <> " then"
  [
    Group("here · " <> name(ctx), listed(rows(ctx, prefix_key))),
    ..list.map(prefix_groups(prefix_key), fn(group) {
      Group(group.title <> then, listed(group.rows))
    })
  ]
}

/// The key that does `action` in `ctx`, as written for a reader, or "" when
/// none does. For a sentence that has to name a key.
pub fn key_for(ctx: Context, prefix_key: String, action: Action) -> String {
  rows(ctx, prefix_key)
  |> list.flat_map(fn(row) { row.keys })
  |> list.find(fn(pair) { pair.1 == action })
  |> result.map(fn(pair) { written(pair.0) })
  |> result.unwrap("")
}

fn written(raw: String) -> String {
  case raw {
    "enter" -> "↵"
    other -> other
  }
}

pub fn name(ctx: Context) -> String {
  case ctx {
    Prompt -> "command line"
    Prefixed -> "prefix"
    LoginForm | LoginBusy -> "sign in"
    ChooserList -> "chooser"
    HelpOverlay -> "keys"
    StudyList -> "study"
    BrowseList -> "browse"
    BrowseFilter -> "filter"
    QueueList -> "queue"
    StatsPage -> "stats"
    TourPage -> "tour"
    SettingsPage(_) -> "settings"
    DrillDone -> "done"
    DrillWaiting -> "waiting"
    DrillEditor -> "editor"
    DrillTerminal -> "editor in the pane"
    DrillSolutionOverEditor(_) -> "solution"
    ConceptList -> "concepts"
    DrillStep(_) -> "concept step"
    DrillChat -> "check for understanding"
    DrillTalk -> "talk to the coach"
    ConceptRate -> "rate the question"
    DrillRate -> "rate the drill"
    ConceptLeave -> "leave the session"
    FollowUpOffer -> "follow-up"
    DrillEmpty
    | DrillEditorAside
    | DrillNumbered
    | DrillCode(_, _)
    | DrillQuiz -> "drill"
  }
}

// --- the rows every context has ---------------------------------------------------

fn global(ctx: Context, prefix_key: String) -> List(Row) {
  let quit = Row("ctrl+c", "", "quit", Unlisted, [#("ctrl+c", Quit)])
  // The way out that works everywhere, the editor in the pane included: the
  // prefix table's `d` (tmux's detach; `q` there numbers the panes).
  let anywhere =
    Row(
      keys.tmux_name(prefix_key) <> " d",
      "quit",
      "quit, from anywhere (a session in progress is ended and saved)",
      Footer,
      [],
    )
  case ctx {
    // A line being typed keeps the prefix key; the prefix's own layer has
    // its Ctrl-C.
    Prompt -> [quit]
    Prefixed -> []
    // Ctrl-C is the editor's: the prefix then Ctrl-C (or d) quits.
    DrillTerminal -> [unlisted([prefix_key], Arm), anywhere]
    _ -> [unlisted([prefix_key], Arm), quit, anywhere]
  }
}

// --- the layers -------------------------------------------------------------------

fn layer(ctx: Context, prefix_key: String) -> List(Row) {
  case ctx {
    Prompt -> [
      Row("↵", "run", "run the command", Unlisted, [#("enter", PromptSubmit)]),
      Row("tab", "complete", "complete the command's name", Unlisted, [
        #("tab", PromptComplete),
      ]),
      Row("↑/↓", "history", "earlier / later lines", Unlisted, [
        #("up", PromptOlder),
        #("down", PromptNewer),
      ]),
      Row("esc", "cancel", "cancel", Unlisted, [#("esc", PromptCancel)]),
      unlisted(["backspace"], PromptErase),
    ]

    Prefixed ->
      list.flatten([
        [unlisted(["esc"], Disarm), unlisted(["ctrl+c"], Quit)],
        list.flat_map(prefix_groups(prefix_key), fn(group) { group.rows }),
      ])

    LoginForm -> [
      Row("tab", "switch", "the other field", Border, [
        #("tab", LoginSwitch),
        #("up", LoginSwitch),
        #("down", LoginSwitch),
      ]),
      Row("↵", "sign in", "sign in", Border, [#("enter", LoginSubmit)]),
      Row("esc", "cancel", "cancel", Border, [#("esc", LoginCancel)]),
      unlisted(["backspace"], LoginErase),
    ]

    LoginBusy -> []

    ChooserList -> [
      Row("j/k", "move", "move", Border, [
        #("j", Move(Down)),
        #("down", Move(Down)),
        #("k", Move(Up)),
        #("up", Move(Up)),
      ]),
      Row("↵", "pick", "pick", Border, [#("enter", ChooserPick)]),
      Row("0-9", "", "pick by number", Unlisted, digits(ChooserNumber)),
      Row("esc", "close", "close", Border, [
        #("esc", ChooserClose),
        #("q", ChooserClose),
      ]),
    ]

    HelpOverlay -> [
      Row("j/k", "scroll", "scroll", Border, [
        #("j", Move(Down)),
        #("down", Move(Down)),
        #("k", Move(Up)),
        #("up", Move(Up)),
      ]),
      unlisted(["ctrl+d", "pagedown"], Move(PageDown)),
      unlisted(["ctrl+u", "pageup"], Move(PageUp)),
      Row("", "any other key closes", "", Border, []),
    ]

    StudyList ->
      list.flatten([
        [
          Row("↵", "start", "start today's sitting", Border, [
            #("enter", StartSitting),
          ]),
        ],
        list_moves(),
        [
          Row("s", "starter set", "queue a starter set", Border, [
            #("s", StarterSet),
          ]),
          Row("m", "more", "study more past today's limit", Border, [
            #("m", StudyMore),
          ]),
          Row(
            "c",
            "concepts",
            "concept sessions: 3-4 steps, then a rating",
            Border,
            [
              #("c", OpenConcepts),
            ],
          ),
        ],
        page_rows(),
      ])

    BrowseList ->
      list.flatten([
        [
          Row("/", "filter", "filter", Border, [#("/", FilterOpen)]),
          Row("a", "add", "add to the queue", Border, [#("a", Add)]),
          Row(
            "A",
            "add all",
            "add every drill shown (all the filter matches)",
            Border,
            [#("A", AddAll)],
          ),
          Row("↵", "practise", "practise this one", Border, [
            #("enter", PractiseShown),
          ]),
          Row("esc", "clear", "clear the filter", Border, [
            #("esc", FilterClear),
          ]),
        ],
        list_moves(),
        page_rows(),
      ])

    BrowseFilter -> [
      Row("↵", "done", "keep the filter and go back to the list", Border, [
        #("enter", FilterClose),
        #("esc", FilterClose),
      ]),
      unlisted(["backspace"], FilterErase),
    ]

    QueueList ->
      list.flatten([
        [
          Row("↵", "practise", "practise this one", Border, [
            #("enter", PractiseQueued),
          ]),
          Row("x", "remove", "remove a new card", Border, [#("x", Remove)]),
        ],
        list_moves(),
        page_rows(),
      ])

    StatsPage -> [
      Row("g", "reload", "reload", Border, [#("g", Reload)]),
      ..page_rows()
    ]

    TourPage -> page_rows()

    SettingsPage(signed_in) -> {
      // Signed in, the limits are the server's: the keys only say so.
      let limits = case signed_in {
        True -> Unlisted
        False -> Border
      }
      list.flatten([
        case signed_in {
          True -> [Row("o", "sign out", "sign out", Border, [#("o", SignOut)])]
          False -> [Row("l", "sign in", "sign in", Border, [#("l", SignIn)])]
        },
        [
          Row("n/N", "new a day", "5 more / fewer new a day", limits, [
            #("n", NewPerDay(5)),
            #("N", NewPerDay(-5)),
          ]),
          Row("u", "no limit", "no limit on new", limits, [#("u", NoNewLimit)]),
          Row("r/R", "reviews a day", "50 more / fewer reviews a day", limits, [
            #("r", ReviewsPerDay(50)),
            #("R", ReviewsPerDay(-50)),
          ]),
          Row(
            "k/K",
            "check first",
            "the chat before the code: on / off in concept sessions (k), on every other drill (K)",
            Border,
            [#("k", ToggleChat(True)), #("K", ToggleChat(False))],
          ),
        ],
        page_rows(),
      ])
    }

    DrillEmpty -> [help_row()]

    DrillDone -> [
      Row("↵", "back to study", "back to study", Border, [
        #("enter", FinishSitting),
        #("esc", FinishSitting),
        #("q", FinishSitting),
      ]),
      help_row(),
    ]

    DrillWaiting -> [
      Row("n", "end the sitting", "stop waiting and end the sitting", Border, [
        #("n", EndWaiting),
      ]),
      Row("esc", "study", "study window; the countdown carries on", Border, [
        #("esc", LeaveDrill),
      ]),
      help_row(),
    ]

    DrillEditor -> [
      Row("esc", "done", "close; the draft is kept", Border, [
        #("esc", EditorClose),
      ]),
      Row("ctrl+r", "run", "save and run", Border, [#("ctrl+r", EditorRun)]),
      Row("ctrl+s", "solution", "look at the solutions", Border, [
        #("ctrl+s", EditorSolution),
      ]),
      Row("tab", "", "indent; shift+tab dedents", Unlisted, []),
      Row("ctrl+k", "", "cut to the end of the line", Unlisted, []),
      Row("home/end", "", "start / end of the line", Unlisted, []),
      Row("?", "", "types a ?; the prefix then ? lists the keys", Unlisted, []),
    ]

    DrillSolutionOverEditor(_) -> [
      Row("s", "back to the editor", "back to the editor", Border, [
        #("s", ToggleSolution),
      ]),
      Row("[ ]", "other solutions", "previous / next solution", Border, [
        #("[", StepSolution(-1)),
        #("]", StepSolution(1)),
      ]),
      Row("j/k", "", "scroll the pane", Unlisted, [
        #("j", Move(Down)),
        #("down", Move(Down)),
        #("k", Move(Up)),
        #("up", Move(Up)),
      ]),
      unlisted(["pagedown"], Move(PageDown)),
      unlisted(["pageup"], Move(PageUp)),
      Row(
        "",
        "",
        "any other key closes the editor first, then does its job",
        Unlisted,
        [],
      ),
      help_row(),
    ]

    DrillEditorAside -> [help_row()]

    DrillTerminal -> {
      let name = keys.tmux_name(prefix_key)
      [
        Row(
          ":wq",
          "save and close",
          "save and quit the editor: the code pane shows what was saved",
          Footer,
          [],
        ),
        Row(
          name <> " o",
          "other pane",
          "the next pane; the editor keeps running (e comes back to it)",
          Footer,
          [],
        ),
        Row(name <> " z", "zoom", "zoom the code pane", Footer, []),
        Row(name <> " P", "prompt", "hide / show the prompt", Footer, []),
        Row(
          name <> " c",
          "coach",
          "ask the coach; "
            <> name
            <> " m mutes it, "
            <> name
            <> " h pages a long reply, "
            <> name
            <> " H shows an earlier hint",
          Footer,
          [],
        ),
        Row(
          name <> " t",
          "talk",
          "talk to the coach: a line to type, ↵ sends it, esc gives the keys back to the editor",
          Footer,
          [],
        ),
        Row(name <> " ?", "keys", "", Footer, []),
        Row(
          name <> " +/-",
          "",
          "in a concept step: help level up / down for this question",
          Unlisted,
          [],
        ),
        Row(
          name <> " f",
          "follow-up",
          "in a concept step: the interviewer's follow-up, once the code passes",
          Footer,
          [],
        ),
        Row(
          name <> " " <> name,
          "",
          "sends " <> name <> " to the editor; every other key is the editor's",
          Unlisted,
          [],
        ),
      ]
    }

    DrillNumbered -> [
      Row("0-9", "pick a pane", "go to the pane with that number", Border, {
        digits(PickPane)
      }),
      Row("", "any other key cancels", "", Border, []),
      help_row(),
    ]

    DrillCode(has_check:, revealed:) -> {
      let checked = case has_check && !revealed {
        True -> Border
        False -> Unlisted
      }
      let stepping = case revealed {
        True -> Border
        False -> Unlisted
      }
      list.flatten([
        [
          Row("e", "edit", "edit in $EDITOR, in the code pane", checked, [
            #("e", EditExternal),
          ]),
          Row("E", "", "edit in the built-in editor", Unlisted, [
            #("E", EditBuiltIn),
          ]),
          Row("r", "run", "run the check", checked, [#("r", RunCheck)]),
          Row(
            "s",
            case revealed {
              True -> "your code"
              False -> "solution"
            },
            "solution / your code",
            Border,
            [#("s", ToggleSolution)],
          ),
          Row("[ ]", "other solutions", "previous / next solution", stepping, [
            #("[", StepSolution(-1)),
            #("]", StepSolution(1)),
          ]),
        ],
        coach_rows(checked),
        drill_rows(),
      ])
    }

    ConceptList -> [
      Row("j/k", "move", "move", Border, [
        #("j", Move(Down)),
        #("down", Move(Down)),
        #("k", Move(Up)),
        #("up", Move(Up)),
      ]),
      Row("↵", "start", "start a session of this concept", Border, [
        #("enter", StartConcept),
      ]),
      Row("s", "group", "the next group of concepts", Border, [
        #("s", NextGroup),
      ]),
      Row("esc", "close", "close", Border, [
        #("esc", CloseConcepts),
        #("q", CloseConcepts),
      ]),
    ]

    DrillStep(revealed:) -> {
      let open = case revealed {
        True -> Unlisted
        False -> Border
      }
      let stepping = case revealed {
        True -> Border
        False -> Unlisted
      }
      list.flatten([
        [
          Row("e", "edit", "edit in $EDITOR, in the code pane", open, [
            #("e", EditExternal),
          ]),
          Row("E", "", "edit in the built-in editor", Unlisted, [
            #("E", EditBuiltIn),
          ]),
          Row("r", "run", "run the check", open, [#("r", RunCheck)]),
          Row(
            "s",
            case revealed {
              True -> "your code"
              False -> "solution"
            },
            "solution / your code",
            Border,
            [#("s", ToggleSolution)],
          ),
          Row("[ ]", "other solutions", "previous / next solution", stepping, [
            #("[", StepSolution(-1)),
            #("]", StepSolution(1)),
          ]),
          Row(
            "n",
            "next",
            "end the question: rate it 0-10 (no rating if it never ran), then the next step",
            Footer,
            [#("n", NextStep)],
          ),
          // Shown only while a follow-up is kept for asking.
          Row(
            "f",
            "follow-up",
            "the interviewer's follow-up, once the code passes",
            Footer,
            [#("f", FollowUpAsk)],
          ),
          // Before +/-, so a narrow key bar keeps it.
          Row(
            "esc",
            "leave session",
            "leave the session: end and save it, or keep going",
            Footer,
            [#("esc", LeaveSession)],
          ),
          Row(
            "+/-",
            "help level",
            "help level up / down for this question only",
            Footer,
            [#("+", NudgeHelp(1)), #("-", NudgeHelp(-1))],
          ),
        ],
        coach_rows(open),
        list.filter(pane_rows(), fn(row) { row.label != "esc" }),
      ])
    }

    DrillChat -> [
      Row(
        "↵",
        "ask",
        "send it to the coach; on an empty line, open the code",
        Border,
        [
          #("enter", ChatSubmit),
        ],
      ),
      Row("^d", "code", "done: open the code", Border, [#("ctrl+d", ChatEnd)]),
      Row("esc", "skip", "skip the check and open the code", Border, [
        #("esc", ChatSkip),
      ]),
      Row("", "", "← → home end backspace edit the line", Unlisted, []),
    ]

    DrillTalk -> [
      Row(
        "↵",
        "send",
        "send it to the coach; on an empty line, close the box",
        Border,
        [#("enter", TalkSend)],
      ),
      Row("esc", "close", "close the box; what was said is kept", Border, [
        #("esc", TalkClose),
        #("ctrl+d", TalkClose),
      ]),
      Row("↑/↓", "scroll", "scroll back through what was said", Border, [
        #("up", TalkScroll(1)),
        #("down", TalkScroll(-1)),
        #("pageup", TalkScroll(5)),
        #("pagedown", TalkScroll(-5)),
      ]),
      Row("", "", "← → home end backspace edit the line", Unlisted, []),
    ]

    ConceptRate ->
      rating_rows(
        RateQuestion,
        MovePick,
        ConfirmPick,
        Row(
          "esc",
          "skip rating",
          "skip the rating: the question is logged unrated",
          Footer,
          [#("esc", SkipRating)],
        ),
      )

    // The concept's picker, its rating the drill's grade: 0-3 again, 4-5
    // hard, 6-8 good, 9-10 easy.
    DrillRate ->
      rating_rows(
        RateDrill,
        MoveDrillPick,
        ConfirmDrillPick,
        Row(
          "esc",
          "back",
          "back to the drill, nothing graded (n there skips it)",
          Footer,
          [#("esc", CloseRating)],
        ),
      )

    FollowUpOffer -> [
      Row("↵", "take it", "take the follow-up: the tests grow", Footer, [
        #("enter", FollowUpTake),
      ]),
      Row(
        "n",
        "next",
        "decline it: another may come, else the question ends",
        Footer,
        [#("n", FollowUpDecline), #("esc", FollowUpDecline)],
      ),
      help_row(),
    ]

    ConceptLeave -> [
      Row(
        "↵",
        "end and save",
        "end the session: the concept's card is reviewed from the rated questions",
        Footer,
        [#("enter", EndSession)],
      ),
      Row("esc", "keep going", "keep going", Footer, [#("esc", KeepSession)]),
      help_row(),
    ]

    DrillQuiz ->
      list.flatten([
        [
          Row("a-d", "answer", "answer", Border, [
            #("a", Answer(0)),
            #("b", Answer(1)),
            #("c", Answer(2)),
            #("d", Answer(3)),
          ]),
          Row("s", "explanation", "show the explanation", Border, [
            #("s", ShowAnswer),
          ]),
        ],
        drill_rows(),
      ])
  }
}

/// The 0-10 rating's keys: the picker, the digits, and a way out.
fn rating_rows(
  rate: fn(Int) -> Action,
  move: fn(Int) -> Action,
  confirm: Action,
  out: Row,
) -> List(Row) {
  [
    Row("←/→", "pick", "move the picker along the 0-10 bar", Footer, [
      #("left", move(-1)),
      #("h", move(-1)),
      #("right", move(1)),
      #("l", move(1)),
    ]),
    Row("↵", "rate", "rate it as the picker stands", Footer, [
      #("enter", confirm),
    ]),
    Row(
      "0-9 t",
      "rate 0-10",
      "how well you understand it now: 0 couldn't have solved it, 5 knew the idea but needed help with the code, t (10) knew it and remembered all of it",
      Footer,
      list.append(digits(rate), [#("t", rate(10))]),
    ),
    out,
    help_row(),
  ]
}

/// The coach's keys in a drill with code to run. The prefix has them too,
/// for when an editor has the keys.
fn coach_rows(place: Place) -> List(Row) {
  [
    Row("c", "coach", "ask the coach now", place, [#("c", CoachAsk)]),
    Row(
      "t",
      "talk",
      "talk to the coach: type a question or an idea, ↵ sends it",
      place,
      [#("t", CoachTalk)],
    ),
    Row("m", "", "mute / unmute the coach's own hints", Unlisted, [
      #("m", CoachMute),
    ]),
    Row("h", "", "the rest of a long reply, a page at a time", Unlisted, [
      #("h", CoachMore),
    ]),
    Row("H", "", "the coach's earlier hints, one at a time", Unlisted, [
      #("H", CoachBack),
    ]),
  ]
}

/// A list's cursor.
fn list_moves() -> List(Row) {
  [
    Row("j/k", "move", "move", Border, [
      #("j", Move(Down)),
      #("down", Move(Down)),
      #("k", Move(Up)),
      #("up", Move(Up)),
    ]),
    Row("g/G", "", "first / last", Unlisted, [
      #("g", Move(Top)),
      #("home", Move(Top)),
      #("G", Move(Bottom)),
      #("end", Move(Bottom)),
    ]),
    Row("^d/^u", "", "ten down / up", Unlisted, [
      #("ctrl+d", Move(PageDown)),
      #("pagedown", Move(PageDown)),
      #("ctrl+u", Move(PageUp)),
      #("pageup", Move(PageUp)),
    ]),
  ]
}

/// What every window but the drill has: a digit alone says how windows are
/// reached, and `?` lists the keys.
fn page_rows() -> List(Row) {
  [
    Row("q", "quit", "quit", Border, [#("q", Quit)]),
    Row("", "", "", Unlisted, digits(WindowHint)),
    help_row(),
  ]
}

fn help_row() -> Row {
  Row("?", "help", "", Footer, [#("?", OpenHelp)])
}

/// What a drill and a quiz share: skipping, rating, the panes, leaving.
fn drill_rows() -> List(Row) {
  [
    Row("n", "skip", "skip", Border, [#("n", Skip)]),
    Row(
      "↵",
      "rate 0-10",
      "done: rate how well you knew it, 0-10, and that is the grade",
      Footer,
      [#("enter", OpenRating)],
    ),
    ..pane_rows()
  ]
}

/// Scrolling, the panes, the prompt, leaving: every drill with panes.
fn pane_rows() -> List(Row) {
  [
    Row("j/k", "", "scroll the pane", Unlisted, [
      #("j", Move(Down)),
      #("down", Move(Down)),
      #("k", Move(Up)),
      #("up", Move(Up)),
    ]),
    Row("^d/^u", "", "scroll ten down / up", Unlisted, [
      #("ctrl+d", Move(PageDown)),
      #("pagedown", Move(PageDown)),
      #("ctrl+u", Move(PageUp)),
      #("pageup", Move(PageUp)),
    ]),
    Row("tab", "pane", "next pane", Border, [#("tab", NextPane)]),
    Row("p", "prompt", "hide / show the prompt", Border, [#("p", TogglePrompt)]),
    Row("esc", "", "back to study (the sitting waits)", Unlisted, [
      #("esc", LeaveDrill),
    ]),
    help_row(),
  ]
}

fn unlisted(names: List(String), action: Action) -> Row {
  Row("", "", "", Unlisted, list.map(names, fn(name) { #(name, action) }))
}

fn digits(action: fn(Int) -> Action) -> List(#(String, Action)) {
  list.map([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], fn(n) {
    #(int.to_string(n), action(n))
  })
}

// --- the prefix table -------------------------------------------------------------

type Kind {
  WindowNumber
  Windows
  Tracks
  PaneArrow
  Panes
  More
}

fn kind(cmd: Command) -> Kind {
  case cmd {
    command.SelectWindow(command.Index(_)) -> WindowNumber
    command.SelectWindow(_) | command.ChooseWindow | command.KillWindow ->
      Windows
    command.SwitchClient(_) | command.ChooseSession -> Tracks
    command.SelectPane(command.Toward(_)) -> PaneArrow
    command.SelectPane(_)
    | command.DisplayPanes
    | command.ZoomPane
    | command.KillPane -> Panes
    command.DetachClient
    | command.CommandPrompt
    | command.ListKeys
    | command.SendPrefix
    | command.SendKeys(_)
    | command.DisplayMessage(_) -> More
  }
}

/// The web app's prefix table (`gleamdrill/ui/tmux/prefix`), as rows, in
/// the groups the help shows. The key that is the prefix itself passes it
/// on, so the table's own binding for that key gives way.
fn prefix_groups(prefix_key: String) -> List(Group) {
  let binds =
    prefix.table() |> list.filter(fn(bind) { raw_of(bind) != prefix_key })
  let of = fn(wanted: Kind) {
    list.filter(binds, fn(bind) { kind(bind.command) == wanted })
  }
  // While the prefix waits, the key bar shows what can follow it.
  let place = fn(hint) {
    case hint {
      "" -> Unlisted
      _ -> Footer
    }
  }
  let each = fn(binds: List(prefix.Bind)) {
    list.map(binds, fn(bind) {
      let hint = short(bind.command)
      Row(prefix.key_name(bind), hint, note(bind), place(hint), [
        #(raw_of(bind), Run(bind.command)),
      ])
    })
  }
  let together = fn(
    label: String,
    hint: String,
    help: String,
    binds: List(prefix.Bind),
  ) {
    Row(
      label,
      hint,
      help,
      place(hint),
      list.map(binds, fn(bind) { #(raw_of(bind), Run(bind.command)) }),
    )
  }
  let name = keys.tmux_name(prefix_key)
  [
    Group("windows", [
      together("0…9", "window", "Window by number", of(WindowNumber)),
      ..each(of(Windows))
    ]),
    Group("tracks", each(of(Tracks))),
    Group(
      "panes",
      list.flatten([
        [together("arrows", "", "Pane in that direction", of(PaneArrow))],
        each(of(Panes)),
        // The app's own: the web has no prompt to fold away.
        [
          Row("P", "", "Hide / show the prompt", Unlisted, [
            #("P", TogglePrompt),
          ]),
        ],
      ]),
    ),
    // The app's own: the web has no coach.
    Group("coach", [
      Row("c", "", "Ask the coach", Unlisted, [#("c", CoachAsk)]),
      Row("t", "", "Talk to the coach", Unlisted, [#("t", CoachTalk)]),
      Row("m", "", "Mute / unmute the coach's own hints", Unlisted, [
        #("m", CoachMute),
      ]),
      Row("h", "", "The rest of the coach's long reply", Unlisted, [
        #("h", CoachMore),
      ]),
      Row("H", "", "The coach's earlier hints", Unlisted, [#("H", CoachBack)]),
      Row("+/-", "", "Help level up / down for this question", Unlisted, [
        #("+", NudgeHelp(1)),
        #("-", NudgeHelp(-1)),
      ]),
      Row("f", "", "The follow-up, in a concept step", Unlisted, [
        #("f", FollowUpAsk),
      ]),
    ]),
    Group(
      "more",
      list.append(each(of(More)), [
        Row(name, "", "Send " <> name <> " through", Unlisted, [
          #(prefix_key, PassPrefix),
        ]),
      ]),
    ),
  ]
}

/// A word for the key bar while the prefix waits, for the few worth one.
fn short(cmd: Command) -> String {
  case cmd {
    command.SelectPane(command.PaneNext) -> "pane"
    command.ZoomPane -> "zoom"
    command.ChooseSession -> "track"
    command.CommandPrompt -> "command"
    command.ListKeys -> "keys"
    command.DetachClient -> "quit"
    _ -> ""
  }
}

/// The table's note, in this app's words where the web's don't fit.
fn note(bind: prefix.Bind) -> String {
  case bind.command {
    command.DetachClient -> "Quit"
    command.CommandPrompt -> "Command line (tmux commands)"
    command.ListKeys -> "This help (? alone works too)"
    // tmux's own prefix, which nothing here takes.
    command.SendPrefix -> ""
    _ -> bind.note
  }
}

/// A table key, etui-spelled.
fn raw_of(bind: prefix.Bind) -> String {
  case bind.ctrl {
    True -> "ctrl+" <> bind.key
    False -> keys.from_web(bind.key)
  }
}
