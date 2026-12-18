//// The terminal app's state and everything that changes it: the screens,
//// tmux's prefix and command line, a sitting and its panes, grading, and
//// the two stores. Which key does what is `keymap`; drawing is `view`.
////
//// Scheduling is the web's own code throughout. The shared `Model` is kept
//// filled for the active track exactly as the web fills it, so
//// `domain/queue` picks today's drills, `domain/guest` records a guest's
//// grades, and `wire` speaks to the server, with nothing re-derived here.

import etui/geometry.{type Rect, Fill, Horizontal, Length, Percentage, Vertical}
import etui/text as etext
import etui/widgets/input
import fsrs
import gleam/dict
import gleam/float
import gleam/int
import gleam/javascript/promise
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import gleamdrill/content/problem.{type Problem}
import gleamdrill/content/problems
import gleamdrill/content/problems/concepts as concept_track
import gleamdrill/content/problems/generated/concepts as catalogue
import gleamdrill/content/problems/generated/followups
import gleamdrill/domain/guest
import gleamdrill/domain/queue
import gleamdrill/domain/track
import gleamdrill/model as web
import gleamdrill/shared/common
import gleamdrill/ui/tmux/command.{type Command}
import gleamdrill/ui/tmux/windows
import gleamdrill_tui/coach
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
import gleamdrill_tui/editor.{type Editor}
import gleamdrill_tui/keymap.{type Action, type Context, type Motion}
import gleamdrill_tui/keys
import gleamdrill_tui/pty
import gleamdrill_tui/run
import gleamdrill_tui/runtime.{type Effect}
import gleamdrill_tui/screen.{type Screen}
import gleamdrill_tui/store
import gleamdrill_tui/sys
import gleamdrill_tui/term_keys
import gleamdrill_tui/theme.{type Theme}
import wire.{type ProblemRef}

// --- the model ------------------------------------------------------------------

pub type Model {
  Model(
    /// The web app's model for the active track: mode, clock, settings,
    /// cards, today's budget, drafts and queues. Everything else here is the
    /// terminal's own.
    shared: web.Model,
    guest: store.Guest,
    /// False when the guest file exists but didn't read: never overwrite it.
    guest_writable: Bool,
    loading: Bool,
    screen: Screen,
    last_screen: Option(Screen),
    last_track: Option(String),
    /// The prefix key, etui-spelled: `ctrl+b`, or `GLEAMDRILL_PREFIX`.
    prefix_key: String,
    armed: Bool,
    prompt: Option(String),
    history: List(String),
    /// How far Up has walked into `history`; -1 is the line being typed.
    history_at: Int,
    message: Option(String),
    /// The list-keys overlay, scrolled this far.
    help: Option(Int),
    chooser: Option(Chooser),
    study_cursor: Int,
    browse: Browse,
    queue_cursor: Int,
    stats: Option(Result(wire.Stats, String)),
    sitting: Option(Sitting),
    login: Option(Login),
    /// Milliseconds since start, for the spinner.
    clock: Int,
    /// Claude watching the drill: `coach.gleam`.
    coach: coach.Coach,
    /// The coach daemon, keeping each concept's score: `coachd.gleam`.
    coachd: coachd.Daemon,
    /// The concepts list, open, with its cursor.
    concepts: Option(Int),
    /// The concepts list's group: the last one chosen, while the app runs.
    concept_group: String,
    /// Concepts whose forgetting since their card's last review the daemon
    /// has been told (`session_started`'s `r`) while the app runs, so a run
    /// of track drills of one concept doesn't count it twice.
    forgotten: List(String),
    /// The colours, at the terminal's depth (`theme.detect`).
    theme: Theme,
    quit: Bool,
  )
}

pub type Chooser {
  /// `sessions`: tracks rather than windows.
  Chooser(sessions: Bool, cursor: Int)
}

pub type Browse {
  Browse(cursor: Int, filter: String, typing: Bool)
}

pub type Login {
  Login(email: String, password: String, on_password: Bool, busy: Bool)
}

pub type Pane {
  PromptPane
  CodePane
  OutputPane
}

pub type Sitting {
  Sitting(
    refs: List(ProblemRef),
    index: Int,
    /// From the study queue, rather than one drill picked to practise.
    studying: Bool,
    ref: ProblemRef,
    problem: Problem,
    draft: String,
    run: web.RunState,
    run_id: Int,
    pane: Pane,
    last_pane: Pane,
    zoomed: Bool,
    /// After the prefix and `q`: the next digit picks a pane.
    numbered: Bool,
    /// The reference solution is up in the code pane.
    revealed: Bool,
    /// Which reference solution is up: `[` and `]` step through them.
    solution: Int,
    /// A solution or an answer has been shown, even if hidden again: the
    /// grade says so.
    peeked: Bool,
    /// For a quiz: the choice made, once made.
    chosen: Option(Int),
    scroll: #(Int, Int, Int),
    started_ms: Int,
    graded: List(#(ProblemRef, fsrs.Rating, Int)),
    /// Waiting on the server to take a grade.
    grading: Bool,
    /// The sitting is over and the summary is up.
    done: Bool,
    /// The built-in editor, open in the code pane.
    editing: Option(Editor),
    /// `$EDITOR`, running in the code pane on a terminal of its own.
    term: Option(Term),
    /// The prompt is folded away to a strip with the drill's title, and the
    /// code and output have the width.
    collapsed: Bool,
    /// Cards graded in this sitting that are due back before it would end
    /// (a learning step: 30m), with when, in `sys.now_ms` time. Each
    /// comes back into the sitting at its time.
    returning: List(#(ProblemRef, Int)),
    /// The list is done but a card is still to come back: the drill window
    /// counts down to it instead of ending.
    waiting: Bool,
    /// A concept session: the sitting's drills are its steps.
    concept: Option(Session),
    /// The check for understanding before this drill's code, while it is up.
    chat: Option(Chat),
    /// A track's drill is done and its 0-10 rating is up, the picker here.
    /// The rating is the grade (`grade_of_score`).
    rating: Option(Int),
    /// Talking to the coach on this drill: the talk box's line and what was
    /// said, kept while the box is closed (a new drill clears it).
    talk: Chat,
    /// The talk box is open, with the pane the focus goes back to.
    talking: Option(Pane),
    /// A track's drill that counts towards a concept: the coach daemon
    /// hears it as that concept's question, and the coach works at the
    /// concept's help level. None in a concept session and on a drill of no
    /// concept.
    learning: Option(Learning),
  )
}

/// A track's drill that counts towards a concept (`concept.of_drill`),
/// told to the coach daemon as a session of that concept with one question
/// (tsk T382): what the coach is briefed with, the question's runs and
/// hints as a concept step keeps them, and where its events stand.
pub type Learning {
  Learning(
    id: String,
    title: String,
    summary: String,
    /// The concept record's summary, and the daemon's memory page (capped),
    /// as read when the drill opened: the coach's first turn carries both.
    record: String,
    memory: String,
    /// The drill's stem in the daemon's events (`concept.stem_of_drill`).
    stem: String,
    /// When the drill opened, in ms: its session's id.
    started: Int,
    seq: Int,
    /// The help level the daemon gave, once heard; 10 until then.
    help: Option(Int),
    announced: Bool,
    awaiting: Option(Int),
    runs: Int,
    passed: Bool,
    runs_to_pass: Option(Int),
    asked_hints: Int,
    auto_hints: Int,
  )
}

/// A concept session riding on a sitting: which concept, its steps, how
/// each went, and the question being played. Each step is a question, rated
/// 0-10 as it ends; the concept's card is reviewed once, when the session
/// ends, by the questions' mean evidence.
pub type Session {
  Session(
    id: String,
    title: String,
    summary: String,
    /// The concept record's summary, for the coach's turns.
    record: String,
    /// The daemon's memory page for the concept, read as the question
    /// started and capped (`coach.read_memory`): the coach's first turn
    /// carries it, "My notes" and all. "" when there is none.
    memory: String,
    /// When it started, in ms: its id in the record and the daemon's log.
    started: Int,
    /// The steps' stems, in the order served: the sitting's refs, by name.
    steps: List(String),
    /// How the steps went, newest first.
    played: List(StepResult),
    /// The question being played: its runs, whether one passed, the run it
    /// first passed on, the questions asked before its code, the hints the
    /// coach gave when asked (`c`) and of its own, and when it started.
    runs: Int,
    passed: Bool,
    runs_to_pass: Option(Int),
    asked: Int,
    asked_hints: Int,
    auto_hints: Int,
    question_at: Int,
    /// The help level the question started at, as the daemon has it; None
    /// while unknown (the daemon off, or not yet heard).
    help: Option(Int),
    /// `+`/`-` on this question.
    nudge: Int,
    /// `question_started` has gone out for the question.
    announced: Bool,
    /// Waiting, since then, for the daemon's state after `session_started`
    /// or `question_finished` (each changes the help level) before
    /// announcing the next question.
    awaiting: Option(Int),
    /// The number of the last event made: ids are `<started>-<n>`.
    seq: Int,
    /// The question is over and its rating is up.
    asking: Bool,
    /// The rating screen's bar picker, 0 to 10: `←`/`→` move it, `↵` rates
    /// by it.
    pick: Int,
    /// A rating just given, and the daemon's state for the concept as it
    /// stood then: the change it makes is said when the daemon tells it.
    rated: Option(Rated),
    /// `esc` was pressed: end the session, or keep going?
    leaving: Bool,
    /// The questions finished, newest first.
    finished: List(Finished),
    /// The steps are done: waiting, since then, for the daemon's evidence
    /// of the last question before the card is reviewed.
    ending: Option(Int),
    /// The card's review, once the session is over.
    ended: Option(Ended),
    /// The question's follow-ups (plan §4): where an offer stands, how
    /// each went (id and outcome, newest first), the asks taken (oldest
    /// first, for the prompt), and the offers made on this question and in
    /// the whole session.
    offer: Offer,
    outcomes: List(#(String, String)),
    taken: List(String),
    offers: Int,
    session_offers: Int,
    /// The run taking a follow-up started, which the coach doesn't answer.
    auto_run: Option(Int),
  )
}

/// A question just rated: when, and the concept's score, help level and
/// rated questions as the daemon had them before.
pub type Rated {
  Rated(at: Int, score: Float, help: Int, questions: Int)
}

/// The rating screen's picker starts in the middle: "knew the idea, needed
/// help with the code".
pub const pick_start = 5

/// How long after a rating its change is still worth saying.
const rated_wait_ms = 10_000

/// Where a question's follow-up stands.
pub type Offer {
  /// The base hasn't passed yet.
  NoOffer
  /// The base passed: the draft runs on each eligible follow-up's harness,
  /// silently, one at a time. `id` is out; `left` come after it.
  Probing(id: String, left: List(String))
  /// One may be had with `f` (the score is below .4).
  Available
  /// The daemon was asked which (`req`), at `since`: "thinking…".
  Choosing(req: String, since: Int)
  /// Offered: `↵` takes it, `n` declines.
  Offered(id: String, ask: String)
  /// Taken: the harness is the follow-up's. `runs` since taking it, the
  /// automatic one included.
  Taken(id: String, ask: String, runs: Int)
  /// No more on this question.
  Closed
}

/// A finished question: its rating (None: skipped with no run) and the
/// daemon's evidence for it, once heard.
pub type Finished {
  Finished(stem: String, rating: Option(Int), e: Option(Float))
}

/// How a session ended: the card's rating and the seconds until it is due,
/// the mean it was graded by, whether that was the daemon's evidence (or the
/// ratings alone, with the daemon off), and the score before and after with
/// the help level now, when the daemon said them.
pub type Ended {
  Ended(
    rating: fsrs.Rating,
    seconds: Int,
    mean: Float,
    evidence: Bool,
    score: Option(#(Float, Float, Int)),
  )
}

pub type StepResult {
  StepResult(
    step: String,
    title: String,
    passed: Bool,
    runs: Int,
    /// Hints and errors the coach pointed out.
    hints: Int,
    /// A solution was shown.
    peeked: Bool,
    /// Questions asked in the check for understanding.
    asked: Int,
    /// Rated 0-10 as it ended; None when skipped with no run.
    rating: Option(Int),
  )
}

/// A chat with the coach: the line being typed, what was said, oldest
/// first (True: the learner), which chat it is, and how many rows back from
/// the newest the transcript is scrolled.
pub type Chat {
  Chat(
    input: input.InputState,
    said: List(#(Bool, String)),
    mode: ChatMode,
    scroll: Int,
  )
}

/// The two chats: the check for understanding, before the code, where the
/// coach is the interviewer; and the talk box, any time on a drill, where
/// it is the learner's coach.
pub type ChatMode {
  BeforeCode
  Talking
}

pub fn new_chat(mode: ChatMode) -> Chat {
  Chat(input: input.state_new(), said: [], mode:, scroll: 0)
}

/// The chat's line: how long it may get.
pub fn chat_widget() -> input.InputWidget {
  input.input_new("restate the problem, or ask what you'd ask an interviewer")
  |> input.with_prompt("› ")
  |> input.with_max_length(600)
}

/// The talk box's line.
pub fn talk_widget() -> input.InputWidget {
  input.input_new("ask the coach anything")
  |> input.with_prompt("› ")
  |> input.with_max_length(600)
}

/// The line a chat types into.
pub fn widget_of(chat: Chat) -> input.InputWidget {
  case chat.mode {
    BeforeCode -> chat_widget()
    Talking -> talk_widget()
  }
}

/// The editor in the code pane: its terminal session, and the file it edits
/// in a folder of its own.
pub type Term {
  /// `name`: the program, for the pane's title (`nvim`). `live`: where nvim
  /// writes the buffer on every change, for the coach; "" for an editor
  /// that can't, whose saved file is watched instead.
  Term(id: Int, dir: String, file: String, name: String, live: String)
}

pub type Msg {
  Booted(Result(wire.BootState, store.ApiError))
  EditorClosed(Result(String, String))
  /// The editor in the code pane exited, with this code.
  TermExited(Int, Int)
  RunFinished(Int, web.RunState)
  Graded(fsrs.Rating, Result(wire.ReviewOutcome, store.ApiError))
  QueueChanged(Result(wire.QueueChange, store.ApiError))
  StatsLoaded(Result(wire.Stats, store.ApiError))
  LoggedIn(Result(wire.Session, store.ApiError))
  DraftSaved(Result(Nil, store.ApiError))
  LoggedOut
  /// The coach's process `id` answered a turn: its text, and whether the
  /// CLI says the turn failed.
  CoachReplied(Int, String, Bool)
  /// The coach's process `id` ended, with its code and its last stderr.
  CoachExited(Int, Int, String)
  /// The coach daemon's process `id` said a line.
  CoachdLine(Int, String)
  /// The coach daemon's process `id` ended, with its code and stderr.
  CoachdExited(Int, Int, String)
  /// A follow-up's harness ran on the draft, silently, for the question
  /// that started at this time.
  FollowUpProbed(Int, String, web.RunState)
}

type Step =
  #(Model, List(Effect(Msg)))

/// Not tmux's C-b: inside tmux (or herdr) the outer one would take it.
pub const default_prefix = "ctrl+a"

pub fn load() -> Step {
  let #(guest_store, writable, upgraded, message) = case store.load_guest() {
    Ok(#(loaded, upgraded)) -> #(loaded, True, upgraded, None)
    Error(reason) -> #(store.empty_guest(), False, False, Some(reason))
  }
  let active =
    store.load_track()
    |> option.to_result(Nil)
    |> result.try(fn(name) {
      case track.exists(name) {
        True -> Ok(name)
        False -> Error(Nil)
      }
    })
    |> result.lazy_or(fn() { list.first(track.all()) })
    |> result.unwrap("")
  let base =
    new(
      guest_store,
      writable,
      sys.env("GLEAMDRILL_PREFIX") |> result.unwrap(default_prefix),
    )
  let base = Model(..base, message:)
  // A track moved onto the new scheduler steps is saved so at once, the
  // normal way, rather than on the next review.
  let base = case upgraded {
    True -> save_guest(base)
    False -> base
  }
  case store.load_token() {
    Some(token) -> open_account(base, token, active)
    None -> #(open_guest(base, active), [])
  }
}

/// A model with nothing open: the study window, no track loaded.
pub fn new(guest: store.Guest, writable: Bool, prefix_key: String) -> Model {
  Model(
    shared: web.default(),
    guest:,
    guest_writable: writable,
    loading: False,
    screen: screen.Study,
    last_screen: None,
    last_track: None,
    prefix_key:,
    armed: False,
    prompt: None,
    history: [],
    history_at: -1,
    message: None,
    help: None,
    chooser: None,
    study_cursor: 0,
    browse: Browse(0, "", False),
    queue_cursor: 0,
    stats: None,
    sitting: None,
    login: None,
    clock: 0,
    coach: coach.new(),
    coachd: coachd.new(),
    concepts: None,
    concept_group: concept.groups() |> list.first |> result.unwrap(""),
    forgotten: [],
    theme: theme.detect(),
    quit: False,
  )
}

// --- the stores -----------------------------------------------------------------

fn now() -> Timestamp {
  timestamp.system_time()
}

/// Fills the shared model from the guest file for one track.
pub fn open_guest(m: Model, name: String) -> Model {
  let settings = store.settings_for(m.guest, name)
  let local = m.guest.local
  let moment = now()
  let shared =
    web.Model(
      ..m.shared,
      mode: web.Guest,
      boot: web.NotStarted,
      now: moment,
      settings:,
      account: m.guest.account,
      active_track: name,
      cards: guest.cards_in(local, name)
        |> list.map(fn(card) { #(card.problem, card) })
        |> dict.from_list,
      today: guest.today(
        local,
        name,
        settings,
        moment,
        store.study_day(m.guest.account),
      ),
      drafts: guest.drafts_in(local, name),
      notes: guest.notes_in(local, name),
      queues: guest.queues_in(local, name),
    )
  store.save_track(name)
  Model(..m, shared:, loading: False, stats: None)
}

fn open_account(m: Model, token: String, name: String) -> Step {
  let shared =
    web.Model(
      ..m.shared,
      mode: web.Account(token),
      boot: web.Syncing,
      active_track: name,
    )
  store.save_track(name)
  #(Model(..m, shared:, loading: True, stats: None), [
    runtime.from_promise(fn() { store.state(token, name) }, Booted),
  ])
}

fn token(m: Model) -> Option(String) {
  case m.shared.mode {
    web.Account(token) -> Some(token)
    web.Guest -> None
  }
}

fn switch_track(m: Model, name: String) -> Step {
  let m = close_session(m)
  let m =
    Model(
      ..m,
      last_track: Some(m.shared.active_track),
      study_cursor: 0,
      queue_cursor: 0,
      browse: Browse(0, "", False),
      sitting: None,
      // The drill went with its sitting.
      screen: case m.screen {
        screen.Drill -> screen.Study
        other -> other
      },
    )
  let #(m, effects) = case m.shared.mode {
    web.Account(token) -> open_account(m, token, name)
    web.Guest -> #(open_guest(m, name), [])
  }
  // The stats on screen were the old track's.
  case m.screen {
    screen.Stats -> {
      let #(m, more) = load_stats(m)
      #(m, list.append(effects, more))
    }
    _ -> #(m, effects)
  }
}

fn apply_boot(m: Model, state: wire.BootState) -> Model {
  let shared =
    web.Model(
      ..m.shared,
      user: Some(state.user),
      boot: web.Synced,
      now: state.now,
      settings: state.settings,
      account: state.account,
      active_track: state.track,
      tracks: state.tracks,
      cards: state.cards
        |> list.map(fn(card) { #(card.problem, card) })
        |> dict.from_list,
      today: state.today,
      drafts: state.drafts,
      notes: state.notes,
      queues: state.queues,
    )
  Model(..m, shared:, loading: False)
}

/// Saves the guest store, saying so when it can't.
fn save_guest(m: Model) -> Model {
  case m.guest_writable {
    False -> m
    True ->
      case store.save_guest(m.guest, now()) {
        Ok(Nil) -> m
        Error(reason) -> say(m, "not saved: " <> reason)
      }
  }
}

/// Signed out by the server: back to the guest store, and say so.
fn signed_out(m: Model) -> Model {
  store.clear_token()
  open_guest(m, m.shared.active_track)
  |> say(store.error_text(store.Unauthorised))
}

fn failed(m: Model, error: store.ApiError) -> Model {
  case error {
    store.Unauthorised -> signed_out(m)
    store.Failed(text) -> say(m, text)
  }
}

pub fn say(m: Model, text: String) -> Model {
  Model(..m, message: Some(text))
}

// --- what's listed ----------------------------------------------------------------

/// Today's drills for the study window: due first, then new, as the web picks.
pub fn today(m: Model) -> List(ProblemRef) {
  queue.build(web.Model(..m.shared, now: now()))
}

/// How many more new drills `m` adds to a sitting.
pub const study_more = 10

/// Today's drills with `extra` more new ones than the daily limit allows.
pub fn today_plus(m: Model, extra: Int) -> List(ProblemRef) {
  let today = m.shared.today
  queue.build(
    web.Model(
      ..m.shared,
      now: now(),
      today: wire.Today(..today, new_remaining: today.new_remaining + extra),
    ),
  )
}

/// Queued new drills the daily limit keeps out of today's list.
pub fn held_back(m: Model) -> Int {
  list.length(today_plus(m, 1_000_000)) - list.length(today(m))
}

pub fn browse_refs(m: Model) -> List(ProblemRef) {
  case m.browse.filter {
    "" -> problems.refs_in(m.shared.active_track)
    query -> problems.search_refs_in(m.shared.active_track, query)
  }
}

/// Every card in the track, soonest due first.
pub fn queued(m: Model) -> List(wire.CardState) {
  dict.values(m.shared.cards)
  |> list.sort(fn(a, b) {
    int.compare(
      fsrs.interval_seconds(a.card, m.shared.now),
      fsrs.interval_seconds(b.card, m.shared.now),
    )
  })
}

/// The windows open now, in the web app's order: number, name and screen.
/// The drill is one of them only while a sitting is up.
pub fn screens(m: Model) -> List(#(Int, String, Screen)) {
  windows.all(
    web.Model(..m.shared, route: case m.sitting {
      Some(_) -> web.DrillRoute
      None -> web.StudyRoute
    }),
  )
  |> list.filter_map(fn(window) {
    use to <- result.map(screen.of_route(window.route))
    #(window.index, window.name, to)
  })
}

// --- the loop's callbacks ---------------------------------------------------------

/// The clock moved on: a frame is wanted when a waiting sitting's card came
/// back, as no key was pressed to bring it.
pub fn update(m: Model, dt: Int) -> #(Model, Bool) {
  let now = sys.now_ms()
  let ticked = tick(Model(..m, clock: m.clock + dt), now)
  let #(ticked, coached) = coach_tick(ticked, now)
  let #(ticked, scored) = coachd_tick(ticked, now)
  #(
    ticked,
    is_waiting(ticked) != is_waiting(m) || fit_term(ticked) || coached || scored,
  )
}

/// The editor in the code pane takes the pane's size (after a resize, a
/// zoom, the prompt folding), and says whether it drew anything since the
/// last frame.
fn fit_term(m: Model) -> Bool {
  case m.sitting {
    Some(Sitting(term: Some(t), ..) as s) -> {
      case m.screen == screen.Drill && !s.revealed {
        True -> {
          let body = window_body()
          case list.key_find(layout(m, s, body).panes, CodePane) {
            Ok(rect) -> {
              let inner = term_area(rect)
              pty.resize(t.id, inner.size.width, inner.size.height)
            }
            Error(Nil) -> Nil
          }
        }
        False -> Nil
      }
      pty.take_dirty(t.id)
    }
    _ -> False
  }
}

/// An editor runs in the code pane: the loop polls often, and draws when it
/// has drawn.
pub fn live(m: Model) -> Bool {
  case m.sitting {
    Some(Sitting(term: Some(_), ..)) -> True
    _ -> False
  }
}

fn term_of(m: Model) -> Option(Term) {
  case m.sitting {
    Some(s) -> s.term
    None -> None
  }
}

/// Whatever a step did, an editor whose drill is gone goes with it: a
/// terminal session never outlives its sitting.
fn reap(before: Model, after: Step) -> Step {
  case term_of(before), term_of(after.0) {
    Some(old), Some(new) if old.id == new.id -> after
    Some(old), _ -> {
      pty.kill(old.id)
      sys.remove_dir(old.dir)
      after
    }
    None, _ -> after
  }
}

fn is_waiting(m: Model) -> Bool {
  case m.sitting {
    Some(s) -> s.waiting
    None -> False
  }
}

pub fn received(m: Model, message: Msg) -> Step {
  let #(after, effects) = receive(m, message)
  // A run of this drill's came back: the coach hears how it went.
  let after = case message, m.sitting {
    RunFinished(id, state), Some(s) if s.run_id == id ->
      coach_ran(after, id, state) |> step_ran(state) |> learning_ran(state)
    _, _ -> after
  }
  reap(m, #(after, effects))
}

fn receive(m: Model, message: Msg) -> Step {
  case message {
    Booted(Ok(state)) -> #(apply_boot(m, state), [])
    Booted(Error(error)) -> #(failed(Model(..m, loading: False), error), [])
    EditorClosed(Ok(text)) -> edited(m, text)
    EditorClosed(Error(reason)) -> #(say(m, reason), [])
    TermExited(id, code) ->
      case m.sitting {
        Some(Sitting(term: Some(t), ..)) if t.id == id -> {
          let result =
            sys.read_file(t.file) |> result.replace_error("the edit was lost")
          pty.kill(id)
          sys.remove_dir(t.dir)
          let m = with_sitting(m, fn(s) { Sitting(..s, term: None) })
          let m = case code {
            0 -> m
            _ -> say(m, "the editor exited with " <> int.to_string(code))
          }
          receive(m, EditorClosed(result))
        }
        // An editor already put away: its file was read then.
        _ -> #(m, [])
      }
    FollowUpProbed(question, id, state) -> #(probed(m, question, id, state), [])
    RunFinished(id, state) ->
      case m.sitting {
        Some(s) if s.run_id != id -> #(m, [])
        // Typing in the built-in editor keeps the keys; the status line
        // says how the run went, as the output may be a tab away.
        Some(Sitting(editing: Some(_), pane: CodePane, ..)) -> #(
          with_sitting(m, fn(s) { Sitting(..s, run: state) })
            |> say(case web.run_passed(state) {
              True -> "passed ✓"
              False -> "failed: see output"
            }),
          [],
        )
        _ -> #(
          with_sitting(m, fn(s) {
            Sitting(..s, run: state, pane: OutputPane, last_pane: s.pane)
          }),
          [],
        )
      }
    Graded(rating, Ok(outcome)) -> {
      let shared =
        web.Model(
          ..m.shared,
          now: outcome.now,
          today: outcome.today,
          cards: common.fold_card(m.shared, m.shared.cards, outcome.card),
          drafts: guest.drop_draft(m.shared.drafts, outcome.card.problem),
        )
      #(advance(Model(..m, shared:), Some(#(rating, outcome.card))), [])
    }
    Graded(_, Error(error)) -> #(
      with_sitting(m, fn(s) { Sitting(..s, grading: False) }) |> failed(error),
      [],
    )
    QueueChanged(Ok(change)) -> {
      let cards =
        list.fold(change.cards, m.shared.cards, fn(cards, card) {
          common.fold_card(m.shared, cards, card)
        })
      let cards = list.fold(change.removed, cards, dict.delete)
      let shared =
        web.Model(..m.shared, now: change.now, today: change.today, cards:)
      let m = Model(..m, shared:)
      #(
        case change.refused, change.removed, change.cards {
          [_, ..], _, _ ->
            say(m, "reviewed cards stay in the queue; suspend them on the web")
          [], [_, ..] as removed, _ ->
            say(m, plural(list.length(removed), "drill") <> " removed")
          [], [], cards ->
            say(m, plural(list.length(cards), "drill") <> " queued")
        },
        [],
      )
    }
    QueueChanged(Error(error)) -> #(failed(m, error), [])
    StatsLoaded(result) -> #(
      Model(..m, stats: Some(result.map_error(result, store.error_text))),
      [],
    )
    LoggedIn(Ok(session)) -> {
      let m = Model(..m, login: None)
      case store.save_token(session.token) {
        Ok(Nil) -> Nil
        Error(_) -> Nil
      }
      let #(m, effects) = open_account(m, session.token, m.shared.active_track)
      #(say(m, "signed in as " <> session.user.email), effects)
    }
    LoggedIn(Error(error)) -> #(
      Model(
        ..m,
        login: option.map(m.login, fn(login) { Login(..login, busy: False) }),
      )
        |> say(case error {
          store.Unauthorised -> "wrong email or password"
          store.Failed(text) -> text
        }),
      [],
    )
    DraftSaved(Ok(Nil)) -> #(m, [])
    DraftSaved(Error(error)) -> #(failed(m, error), [])
    LoggedOut -> #(m, [])
    CoachReplied(id, text, is_error) -> #(
      coach_replied(m, id, text, is_error),
      [],
    )
    CoachExited(id, code, stderr) -> #(coach_exited(m, id, code, stderr), [])
    CoachdLine(id, line) -> #(coachd_said(m, id, coachd.parse(line)), [])
    CoachdExited(id, code, stderr) -> #(coachd_exited(m, id, code, stderr), [])
  }
}

pub fn keypressed(m: Model, raw: String) -> Step {
  let ctx = context(m)
  // A message lasts until the next key, and the prefix is spent by it.
  let next = Model(..m, message: None, armed: False)
  reap(m, case keymap.resolve(ctx, next.prefix_key, raw) {
    Ok(action) -> perform(next, ctx, action)
    Error(Nil) -> unbound(next, ctx, raw)
  })
}

pub fn quit(m: Model) -> Bool {
  m.quit
}

/// Quits, keeping what the built-in editor holds, and what the editor in
/// the code pane last saved.
fn quitting(m: Model) -> Step {
  use m <- settled(m)
  let #(m, effects) = close_editor(m)
  let m = close_session(m)
  #(Model(..stop_coach(m), coachd: coachd.quit(m.coachd), quit: True), effects)
}

/// Pasted text, as one piece: into the built-in editor, the command line or
/// the sign-in form, whichever is taking keys.
pub fn pasted(m: Model, text: String) -> Step {
  let line = string.replace(text, "\r", "") |> string.replace("\n", " ")
  case m.prompt, m.login, m.sitting {
    Some(prompt), _, _ -> #(Model(..m, prompt: Some(prompt <> line)), [])
    None, Some(Login(busy: False, ..) as login), _ -> #(
      Model(
        ..m,
        login: Some(case login.on_password {
          True -> Login(..login, password: login.password <> string.trim(line))
          False -> Login(..login, email: login.email <> string.trim(line))
        }),
      ),
      [],
    )
    None, None, Some(Sitting(chat: Some(chat), ..))
      if m.screen == screen.Drill && m.help == None && m.chooser == None
    -> #(
      with_sitting(m, fn(s) { Sitting(..s, chat: Some(chat_paste(chat, line))) }),
      [],
    )
    None, None, Some(Sitting(talking: Some(_), ..))
      if m.screen == screen.Drill && m.help == None && m.chooser == None
    -> #(
      with_sitting(m, fn(s) { Sitting(..s, talk: chat_paste(s.talk, line)) }),
      [],
    )
    None,
      None,
      Some(Sitting(term: Some(t), pane: CodePane, revealed: False, ..))
      if m.screen == screen.Drill && m.help == None && m.chooser == None
    -> {
      pty.paste(t.id, text)
      #(m, [])
    }
    None, None, Some(Sitting(editing: Some(e), pane: CodePane, ..))
      if m.screen == screen.Drill
    -> #(
      with_sitting(m, fn(s) {
        Sitting(..s, editing: Some(editor.paste(e, text)))
      }),
      [],
    )
    _, _, _ -> #(m, [])
  }
}

/// A spinner is on screen.
pub fn animating(m: Model) -> Bool {
  m.loading
  || { m.screen == screen.Stats && m.stats == None }
  || { m.screen == screen.Drill && coach.thinking(m.coach) }
  || case m.sitting, m.login {
    Some(Sitting(run: web.Running(_, _), ..)), _ -> True
    _, Some(Login(busy: True, ..)) -> True
    _, _ -> False
  }
}

// --- the command line -------------------------------------------------------------

fn recall(m: Model, at: Int) -> Step {
  case at < 0, list.drop(m.history, at) {
    True, _ -> #(Model(..m, prompt: Some(""), history_at: -1), [])
    False, [line, ..] -> #(Model(..m, prompt: Some(line), history_at: at), [])
    False, [] -> #(m, [])
  }
}

pub fn run_command(m: Model, cmd: Command) -> Step {
  case cmd {
    command.SelectWindow(target) ->
      case screen_target(m, target) {
        Ok(to) -> go_to(m, to)
        Error(reason) -> #(say(m, reason), [])
      }
    command.ChooseWindow -> #(
      Model(..m, chooser: Some(Chooser(False, number_of(m, m.screen)))),
      [],
    )
    command.ChooseSession -> #(
      Model(
        ..m,
        chooser: Some(Chooser(True, track_position(m.shared.active_track))),
      ),
      [],
    )
    command.KillWindow ->
      case m.screen, m.sitting {
        screen.Drill, Some(_) -> {
          use m <- settled(m)
          let #(m, effects) = close_editor(m)
          let m = close_session(m)
          #(Model(..m, sitting: None, screen: screen.Study), effects)
        }
        _, _ -> go_to(m, screen.Study)
      }
    command.SwitchClient(target) ->
      case track_target(m, target) {
        Ok(name) if name == m.shared.active_track -> #(m, [])
        Ok(name) -> settled(m, switch_track(_, name))
        Error(reason) -> #(say(m, reason), [])
      }
    command.DetachClient -> quitting(m)
    command.CommandPrompt -> #(Model(..m, prompt: Some(""), history_at: -1), [])
    command.ListKeys -> #(Model(..m, help: Some(0)), [])
    command.SendPrefix -> #(
      say(m, "nothing here takes " <> keys.tmux_name(m.prefix_key)),
      [],
    )
    command.SendKeys(sent) ->
      list.fold(sent, #(m, []), fn(acc, key) {
        let #(m, effects) = acc
        let #(m, more) = keypressed(m, keys.from_web(key))
        #(m, list.append(effects, more))
      })
    command.DisplayMessage(text) -> #(say(m, text), [])
    command.SelectPane(target) -> on_drill(m, fn(s) { select_pane(s, target) })
    command.DisplayPanes -> on_drill(m, fn(s) { Sitting(..s, numbered: True) })
    command.ZoomPane -> on_drill(m, fn(s) { Sitting(..s, zoomed: !s.zoomed) })
    command.KillPane ->
      case m.sitting {
        Some(s)
          if m.screen == screen.Drill && s.pane == CodePane && s.revealed
        -> #(with_sitting(m, fn(s) { Sitting(..s, revealed: False) }), [])
        Some(s) if m.screen == screen.Drill -> #(
          say(m, "can't kill the " <> pane_name(s.pane) <> " pane"),
          [],
        )
        _ -> #(say(m, "no panes here"), [])
      }
  }
}

fn on_drill(m: Model, change: fn(Sitting) -> Sitting) -> Step {
  case m.screen == screen.Drill && option.is_some(m.sitting) {
    True -> #(with_sitting(m, change), [])
    False -> #(say(m, "panes are on the drill window"), [])
  }
}

fn with_sitting(m: Model, change: fn(Sitting) -> Sitting) -> Model {
  Model(..m, sitting: option.map(m.sitting, change))
}

fn go_to(m: Model, to: Screen) -> Step {
  case to == m.screen {
    True -> #(m, [])
    False -> {
      let m = Model(..m, screen: to, last_screen: Some(m.screen), chooser: None)
      case to {
        screen.Stats -> load_stats(m)
        _ -> #(m, [])
      }
    }
  }
}

/// A screen's window number, or 0 for one that isn't open.
fn number_of(m: Model, of: Screen) -> Int {
  list.find(screens(m), fn(open) { open.2 == of })
  |> result.map(fn(open) { open.0 })
  |> result.unwrap(0)
}

/// The screen a target names, or tmux's complaint.
fn screen_target(m: Model, target: command.Target) -> Result(Screen, String) {
  let open = screens(m)
  let count = list.length(open)
  let here = number_of(m, m.screen)
  let at = fn(n: Int) {
    list.find(open, fn(window) { window.0 == n })
    |> result.map(fn(window) { window.2 })
    |> result.replace_error("can't find window: " <> int.to_string(n))
  }
  case target {
    command.Index(n) -> at(n)
    command.Next -> at({ here + 1 } % count)
    command.Previous -> at({ here - 1 + count } % count)
    command.Last ->
      case m.last_screen {
        Some(to) ->
          case list.any(open, fn(window) { window.2 == to }) {
            True -> Ok(to)
            False -> Error("no last window")
          }
        None -> Error("no last window")
      }
    command.Named(name) ->
      case
        list.filter(open, fn(window) { string.starts_with(window.1, name) })
      {
        [#(_, _, to)] -> Ok(to)
        _ -> Error("can't find window: " <> name)
      }
  }
}

pub fn track_position(name: String) -> Int {
  list.index_map(track.all(), fn(t, i) { #(t, i) })
  |> list.key_find(name)
  |> result.unwrap(0)
}

fn track_target(m: Model, target: command.Target) -> Result(String, String) {
  let tracks = track.all()
  let count = list.length(tracks)
  let here = track_position(m.shared.active_track)
  let at = fn(i) {
    list.drop(tracks, i)
    |> list.first
    |> result.replace_error("can't find client")
  }
  case target {
    command.Index(n) -> at(n)
    command.Next -> at({ here + 1 } % count)
    command.Previous -> at({ here - 1 + count } % count)
    command.Last -> option.to_result(m.last_track, "no last client")
    // An exact name wins over the names it starts, as in tmux.
    command.Named(name) ->
      case
        list.find(tracks, fn(t) { track.slug(t) == name || t == name }),
        list.filter(tracks, fn(t) {
          string.starts_with(track.slug(t), name) || string.starts_with(t, name)
        })
      {
        Ok(one), _ | _, [one] -> Ok(one)
        _, _ -> Error("can't find client: " <> name)
      }
  }
}

// --- keys -------------------------------------------------------------------------
//
// `keymap` says what each key does in each context. Here: which context the
// model is in, and what each action does to it.

/// What has the keys: the command line, the prefix, an overlay, or the page.
pub fn context(m: Model) -> Context {
  case m.prompt, m.armed, m.login, m.chooser, m.help {
    Some(_), _, _, _, _ -> keymap.Prompt
    None, True, _, _, _ -> keymap.Prefixed
    None, False, Some(Login(busy: True, ..)), _, _ -> keymap.LoginBusy
    None, False, Some(_), _, _ -> keymap.LoginForm
    None, False, None, Some(_), _ -> keymap.ChooserList
    None, False, None, None, Some(_) -> keymap.HelpOverlay
    None, False, None, None, None ->
      case m.concepts {
        Some(_) -> keymap.ConceptList
        None -> page_context(m)
      }
  }
}

/// The page's own context, whatever is drawn over it.
pub fn page_context(m: Model) -> Context {
  case m.screen {
    screen.Study -> keymap.StudyList
    screen.Browse ->
      case m.browse.typing {
        True -> keymap.BrowseFilter
        False -> keymap.BrowseList
      }
    screen.Queue -> keymap.QueueList
    screen.Stats -> keymap.StatsPage
    screen.Tour -> keymap.TourPage
    screen.Settings ->
      keymap.SettingsPage(signed_in: case m.shared.mode {
        web.Account(_) -> True
        web.Guest -> False
      })
    screen.Drill ->
      case m.sitting {
        None -> keymap.DrillEmpty
        Some(s) -> drill_context(s)
      }
  }
}

fn drill_context(s: Sitting) -> Context {
  case s {
    Sitting(done: True, ..) -> keymap.DrillDone
    // Counting down to a card coming back.
    Sitting(waiting: True, ..) -> keymap.DrillWaiting
    // A track's drill is done: how well was it known?
    Sitting(rating: Some(_), ..) -> keymap.DrillRate
    // A concept's steps are done: how well was it understood?
    Sitting(concept: Some(Session(asking: True, ..)), ..) -> keymap.ConceptRate
    // Leaving it: end and save, or keep going?
    Sitting(concept: Some(Session(leaving: True, ..)), ..) ->
      keymap.ConceptLeave
    // A follow-up is offered: take it, or go on.
    Sitting(concept: Some(Session(offer: Offered(..), ..)), ..) ->
      keymap.FollowUpOffer
    // The check for understanding, before the code.
    Sitting(chat: Some(_), ..) -> keymap.DrillChat
    // Talking to the coach: the box has the keys, whatever pane is behind.
    Sitting(talking: Some(_), ..) -> keymap.DrillTalk
    // Everything but the prefix is the editor's. Behind a solution, or with
    // another pane up, the drill's keys work as ever.
    Sitting(term: Some(_), pane: CodePane, revealed: False, ..) ->
      keymap.DrillTerminal
    Sitting(editing: Some(_), pane: CodePane, revealed: False, ..) ->
      keymap.DrillEditor
    // The editor waits behind a solution while the solutions are looked
    // through.
    Sitting(editing: Some(_), pane: CodePane, ..) ->
      keymap.DrillSolutionOverEditor(has_check: option.is_some(s.problem.check))
    Sitting(editing: Some(_), ..) -> keymap.DrillEditorAside
    Sitting(numbered: True, ..) -> keymap.DrillNumbered
    _ -> open_drill(s)
  }
}

/// A drill with nothing between it and its keys.
fn open_drill(s: Sitting) -> Context {
  case s.problem.quiz, s.concept {
    _, Some(_) -> keymap.DrillStep(revealed: s.revealed)
    Some(_), None -> keymap.DrillQuiz
    None, None ->
      keymap.DrillCode(
        has_check: option.is_some(s.problem.check),
        revealed: s.revealed,
      )
  }
}

/// The context whose keys are worth showing: the page's. With the editor
/// left open behind another pane, that is the drill's, as any of its keys
/// closes the editor and then does its job.
pub fn hint_context(m: Model) -> Context {
  case page_context(m), m.sitting {
    keymap.DrillEditorAside, Some(s) -> open_drill(s)
    ctx, _ -> ctx
  }
}

/// A key for the page itself, with the prefix and Ctrl-C meaning nothing
/// special: what the prefix passes on.
fn page_key(m: Model, raw: String) -> Step {
  let ctx = page_context(m)
  case keymap.resolve_local(ctx, m.prefix_key, raw) {
    Ok(action) -> perform(m, ctx, action)
    Error(Nil) -> unbound(m, ctx, raw)
  }
}

/// A key the context's layer doesn't have.
fn unbound(m: Model, ctx: Context, raw: String) -> Step {
  case keymap.fallback(ctx) {
    keymap.Ignore -> #(m, [])
    keymap.TypeText -> #(typed(m, ctx, raw), [])
    keymap.Dismiss -> #(Model(..m, help: None), [])
    // As in the web: a key the prefix table lacks is the page's.
    keymap.ToPage -> page_key(m, raw)
    // So a grade or a skip never loses what was typed.
    keymap.CloseEditorFirst -> {
      let #(m, effects) = close_editor(m)
      let #(m, more) = page_key(m, raw)
      #(m, list.append(effects, more))
    }
    keymap.Unnumber -> #(
      with_sitting(m, fn(s) { Sitting(..s, numbered: False) }),
      [],
    )
  }
}

/// `raw` typed into the field that has the keys.
fn typed(m: Model, ctx: Context, raw: String) -> Model {
  case ctx, keys.printable(raw), m.sitting {
    // Everything is the editor's: it knows its own keys.
    keymap.DrillEditor, _, Some(Sitting(editing: Some(e), ..) as s) ->
      Model(..m, sitting: Some(Sitting(..s, editing: Some(editor.key(e, raw)))))
    keymap.DrillTerminal, _, Some(Sitting(term: Some(t), ..)) -> {
      pty.send_key(t.id, term_keys.encode(raw))
      m
    }
    keymap.DrillChat, _, Some(Sitting(chat: Some(chat), ..) as s) ->
      Model(..m, sitting: Some(Sitting(..s, chat: Some(chat_key(chat, raw)))))
    keymap.DrillTalk, _, Some(s) ->
      Model(..m, sitting: Some(Sitting(..s, talk: chat_key(s.talk, raw))))
    keymap.Prompt, Ok(char), _ ->
      Model(..m, prompt: option.map(m.prompt, fn(text) { text <> char }))
    keymap.LoginForm, Ok(char), _ ->
      Model(
        ..m,
        login: option.map(m.login, fn(login) {
          case login.on_password {
            True -> Login(..login, password: login.password <> char)
            False -> Login(..login, email: login.email <> char)
          }
        }),
      )
    keymap.BrowseFilter, Ok(char), _ ->
      Model(
        ..m,
        browse: Browse(..m.browse, cursor: 0, filter: m.browse.filter <> char),
      )
    _, _, _ -> m
  }
}

/// What an action does. Every action has an arm, so a new one cannot
/// compile unhandled.
fn perform(m: Model, ctx: Context, action: Action) -> Step {
  case action {
    keymap.Arm -> #(Model(..m, armed: True), [])
    keymap.Disarm -> #(m, [])
    // Twice sends it on: in the editor, C-a C-a is the start of the line.
    keymap.PassPrefix -> page_key(m, m.prefix_key)
    keymap.Quit -> quitting(m)
    keymap.Run(cmd) -> run_command(m, cmd)
    keymap.OpenHelp -> #(Model(..m, help: Some(0)), [])
    keymap.WindowHint(n) -> #(say(m, window_hint(m, n)), [])
    keymap.Move(motion) -> #(move(m, ctx, motion), [])

    keymap.PromptCancel -> #(Model(..m, prompt: None, history_at: -1), [])
    keymap.PromptSubmit -> submit_prompt(m)
    keymap.PromptComplete ->
      case command.complete(option.unwrap(m.prompt, "")) {
        Ok(name) -> #(Model(..m, prompt: Some(name <> " ")), [])
        Error(Nil) -> #(m, [])
      }
    keymap.PromptOlder -> recall(m, m.history_at + 1)
    keymap.PromptNewer -> recall(m, m.history_at - 1)
    keymap.PromptErase -> #(
      Model(..m, prompt: option.map(m.prompt, string.drop_end(_, 1))),
      [],
    )

    keymap.LoginCancel -> #(Model(..m, login: None), [])
    keymap.LoginSwitch -> #(
      Model(
        ..m,
        login: option.map(m.login, fn(login) {
          Login(..login, on_password: !login.on_password)
        }),
      ),
      [],
    )
    keymap.LoginSubmit -> submit_login(m)
    keymap.LoginErase -> #(
      Model(
        ..m,
        login: option.map(m.login, fn(login) {
          case login.on_password {
            True -> Login(..login, password: string.drop_end(login.password, 1))
            False -> Login(..login, email: string.drop_end(login.email, 1))
          }
        }),
      ),
      [],
    )

    keymap.ChooserPick ->
      case m.chooser {
        Some(chooser) -> choose(m, chooser, chooser.cursor)
        None -> #(m, [])
      }
    keymap.ChooserNumber(n) ->
      case m.chooser {
        Some(chooser) ->
          case n < chooser_count(m, chooser) {
            True -> choose(m, chooser, n)
            False -> #(m, [])
          }
        None -> #(m, [])
      }
    keymap.ChooserClose -> #(Model(..m, chooser: None), [])

    keymap.StartSitting ->
      case today(m) {
        [] -> #(
          say(
            m,
            "nothing due: "
              <> window_keys(m, screen.Browse)
              <> " to browse and add drills, or "
              <> keymap.key_for(
              keymap.StudyList,
              m.prefix_key,
              keymap.StarterSet,
            )
              <> " for a starter set",
          ),
          [],
        )
        refs -> settled(m, fn(m) { #(start_sitting(m, refs, True), []) })
      }
    keymap.StarterSet ->
      enqueue(m, common.starter_refs(m.shared, m.shared.active_track))
    keymap.StudyMore ->
      case held_back(m) {
        0 -> #(say(m, "nothing past today's limit: add drills in browse"), [])
        _ ->
          settled(m, fn(m) {
            #(start_sitting(m, today_plus(m, study_more), True), [])
          })
      }

    keymap.FilterOpen -> #(
      Model(..m, browse: Browse(..m.browse, typing: True)),
      [],
    )
    keymap.FilterClose -> #(
      Model(..m, browse: Browse(..m.browse, typing: False)),
      [],
    )
    keymap.FilterErase -> #(
      Model(
        ..m,
        browse: Browse(
          ..m.browse,
          cursor: 0,
          filter: string.drop_end(m.browse.filter, 1),
        ),
      ),
      [],
    )
    keymap.FilterClear -> #(Model(..m, browse: Browse(0, "", False)), [])
    keymap.PractiseShown ->
      case shown(m) {
        Ok(ref) -> settled(m, fn(m) { #(start_sitting(m, [ref], False), []) })
        Error(Nil) -> #(m, [])
      }
    keymap.Add ->
      case shown(m) {
        Ok(ref) ->
          case web.is_queued(m.shared, ref) {
            True -> #(say(m, ref.title <> " is already queued"), [])
            False -> enqueue(m, [ref])
          }
        Error(Nil) -> #(m, [])
      }
    // Everything listed, so with a `/` filter, everything it matches.
    keymap.AddAll ->
      enqueue(
        m,
        list.filter(browse_refs(m), fn(ref) { !web.is_queued(m.shared, ref) }),
      )

    keymap.PractiseQueued ->
      case queued_here(m) {
        Ok(card) ->
          settled(m, fn(m) { #(start_sitting(m, [card.problem], False), []) })
        Error(Nil) -> #(m, [])
      }
    keymap.Remove ->
      case queued_here(m) {
        Ok(card) -> dequeue(m, card.problem)
        Error(Nil) -> #(m, [])
      }

    keymap.Reload -> load_stats(m)

    keymap.SignIn ->
      case m.shared.mode {
        web.Guest -> #(Model(..m, login: Some(Login("", "", False, False))), [])
        web.Account(_) -> #(m, [])
      }
    keymap.SignOut ->
      case m.shared.mode {
        web.Account(token) -> {
          store.clear_token()
          let m = open_guest(m, m.shared.active_track) |> say("signed out")
          #(m, [
            runtime.from_promise(fn() { store.logout(token) }, fn(_) {
              LoggedOut
            }),
          ])
        }
        web.Guest -> #(m, [])
      }
    keymap.NewPerDay(by) -> set_limits(m, step_new(_, by))
    keymap.NoNewLimit ->
      set_limits(m, fn(s) { wire.Settings(..s, new_per_day: no_limit) })
    keymap.ReviewsPerDay(by) ->
      set_limits(m, fn(s) { reviews_per_day(s, s.reviews_per_day + by) })

    keymap.FinishSitting -> {
      use m <- settled(m)
      let m = close_session(m)
      #(Model(..m, sitting: None, screen: screen.Study, last_screen: None), [])
    }
    // The card stays due in the study window.
    keymap.EndWaiting -> #(
      with_sitting(m, fn(s) {
        Sitting(..s, waiting: False, returning: [], done: True)
      }),
      [],
    )
    keymap.LeaveDrill -> go_to(m, screen.Study)

    keymap.EditorClose -> close_editor(m)
    // The draft is kept and the editor waits behind the solution.
    keymap.EditorSolution ->
      case m.sitting {
        Some(Sitting(editing: Some(e), ..)) -> {
          let #(m, effects) = edited(m, editor.text(e))
          #(with_sitting(m, reveal(_, True)), effects)
        }
        _ -> #(m, [])
      }
    // Kept and run, with the editor still open.
    keymap.EditorRun ->
      case m.sitting {
        Some(Sitting(editing: Some(e), ..)) -> {
          let #(m, effects) = edited(m, editor.text(e))
          let #(m, more) = in_sitting(m, start_run(m, _))
          #(m, list.append(effects, more))
        }
        _ -> #(m, [])
      }

    keymap.EditExternal ->
      case m.sitting {
        // Already open: back to it.
        Some(Sitting(term: Some(_), ..)) -> #(
          with_sitting(m, fn(s) {
            Sitting(..s, pane: CodePane, last_pane: s.pane, revealed: False)
          }),
          [],
        )
        _ -> in_sitting(m, edit(m, _))
      }
    keymap.EditBuiltIn ->
      case m.sitting {
        Some(Sitting(term: Some(_), ..)) -> #(
          say(m, "the editor is open in the code pane: :wq closes it"),
          [],
        )
        _ -> in_sitting(m, fn(s) { #(open_editor(m, s), []) })
      }
    // What the editor in the pane has saved (`:w`) is what runs.
    keymap.RunCheck -> {
      let #(m, effects) = synced(m)
      let #(m, more) = in_sitting(m, start_run(m, _))
      #(m, list.append(effects, more))
    }
    keymap.ToggleSolution -> #(
      with_sitting(m, fn(s) { reveal(s, !s.revealed) }),
      [],
    )
    keymap.ShowAnswer -> #(
      with_sitting(m, fn(s) {
        Sitting(..s, revealed: True, peeked: True, pane: OutputPane)
      }),
      [],
    )
    keymap.StepSolution(by) -> #(with_sitting(m, step_solution(_, by)), [])
    // In a concept session a skip ends the question as `n` does, so
    // every ending is logged.
    keymap.Skip -> {
      use m <- settled(m)
      case m.sitting {
        Some(Sitting(concept: Some(_), ..)) -> #(end_question(m), [])
        _ -> #(advance(m, None), [])
      }
    }
    keymap.Answer(n) -> #(
      with_sitting(m, fn(s) { Sitting(..s, chosen: Some(n), pane: OutputPane) }),
      [],
    )
    keymap.OpenRating -> #(
      with_sitting(m, fn(s) { Sitting(..s, rating: Some(pick_start)) }),
      [],
    )
    keymap.RateDrill(score) -> rate_drill(m, score)
    keymap.MoveDrillPick(delta) -> #(
      with_sitting(m, fn(s) {
        Sitting(
          ..s,
          rating: option.map(s.rating, fn(pick) {
            int.clamp(pick + delta, min: 0, max: 10)
          }),
        )
      }),
      [],
    )
    keymap.ConfirmDrillPick ->
      case m.sitting {
        Some(Sitting(rating: Some(pick), ..)) -> rate_drill(m, pick)
        _ -> #(m, [])
      }
    keymap.CloseRating -> #(
      with_sitting(m, fn(s) { Sitting(..s, rating: None) }),
      [],
    )
    keymap.NextPane -> #(
      with_sitting(m, fn(s) { select_pane(s, command.PaneNext) }),
      [],
    )
    keymap.PickPane(n) -> #(
      with_sitting(m, fn(s) { select_pane(s, command.PaneIndex(n)) }),
      [],
    )
    keymap.TogglePrompt -> on_drill(m, toggle_prompt)
    keymap.CoachAsk -> #(coach_ask(m), [])
    keymap.CoachMute -> {
      let muted = !m.coach.muted
      let m = Model(..m, coach: coach.Coach(..m.coach, muted:))
      #(
        say(m, case muted {
          True ->
            "coach muted: it speaks only when asked ("
            <> coach_key(m, keymap.CoachAsk)
            <> ")"
          False -> "coach unmuted"
        }),
        [],
      )
    }
    keymap.CoachMore -> #(more_of_reply(m), [])
    keymap.CoachTalk -> #(open_talk(m), [])
    keymap.TalkSend -> #(talk_submit(m), [])
    keymap.TalkClose -> #(close_talk(m), [])
    keymap.TalkScroll(by) -> #(
      with_sitting(m, fn(s) {
        Sitting(
          ..s,
          talk: Chat(..s.talk, scroll: int.clamp(s.talk.scroll + by, 0, 1000)),
        )
      }),
      [],
    )
    keymap.CoachBack ->
      case m.coach.said {
        [] -> #(say(m, "the coach hasn't said anything on this drill yet"), [])
        _ -> #(Model(..m, coach: coach.step_back(m.coach)), [])
      }

    keymap.OpenConcepts -> #(
      Model(..m, concepts: Some(0))
        |> wake_coachd(sys.now_ms())
        |> get_states
        |> get_histories,
      [],
    )
    keymap.CloseConcepts -> #(Model(..m, concepts: None), [])
    keymap.NextGroup -> #(
      Model(
        ..m,
        concept_group: concept.next_group(m.concept_group),
        concepts: Some(0),
      ),
      [],
    )
    keymap.StartConcept ->
      case m.concepts {
        Some(cursor) ->
          case list.drop(group_concepts(m), cursor) |> list.first {
            Ok(c) ->
              settled(Model(..m, concepts: None), fn(m) {
                #(start_concept(m, c), [])
              })
            Error(Nil) -> #(Model(..m, concepts: None), [])
          }
        None -> #(m, [])
      }
    keymap.NextStep -> {
      use m <- settled(m)
      #(end_question(m), [])
    }
    keymap.RateQuestion(rating) -> #(rate_question(m, rating), [])
    keymap.MovePick(delta) -> #(move_pick(m, delta), [])
    keymap.ConfirmPick -> #(confirm_pick(m), [])
    keymap.NudgeHelp(delta) -> #(nudge_help(m, delta), [])
    keymap.FollowUpAsk -> #(ask_follow_up(m), [])
    keymap.FollowUpTake -> take_follow_up(m)
    keymap.FollowUpDecline -> {
      use m <- settled(m)
      #(decline_follow_up(m), [])
    }
    keymap.SkipRating -> #(skip_rating(m), [])
    keymap.LeaveSession -> #(
      with_session(m, fn(session) { Session(..session, leaving: True) }),
      [],
    )
    keymap.KeepSession -> #(
      with_session(m, fn(session) { Session(..session, leaving: False) }),
      [],
    )
    keymap.EndSession -> {
      use m <- settled(m)
      #(end_session(m), [])
    }
    keymap.ChatSubmit -> #(chat_submit(m), [])
    keymap.ChatEnd -> #(end_chat(m, False), [])
    keymap.ChatSkip -> #(end_chat(m, True), [])
    keymap.ToggleChat(in_concepts) -> {
      let store = m.guest.concepts
      let settings = case in_concepts {
        True ->
          concept.Settings(
            ..store.settings,
            chat_concepts: !store.settings.chat_concepts,
          )
        False ->
          concept.Settings(
            ..store.settings,
            chat_drills: !store.settings.chat_drills,
          )
      }
      let m =
        Model(
          ..m,
          guest: store.Guest(
            ..m.guest,
            concepts: concept.Store(..store, settings:),
          ),
        )
        |> save_guest
      #(say(m, chat_text(settings)), [])
    }
  }
}

/// Whether the check for understanding comes before the code, as a line.
pub fn chat_text(s: concept.Settings) -> String {
  let on = fn(b) {
    case b {
      True -> "on"
      False -> "off"
    }
  }
  "check for understanding: "
  <> on(s.chat_concepts)
  <> " in concept sessions, "
  <> on(s.chat_drills)
  <> " on other drills"
}

fn in_sitting(m: Model, then: fn(Sitting) -> Step) -> Step {
  case m.sitting {
    Some(s) -> then(s)
    None -> #(m, [])
  }
}

/// A list's cursor, the chooser's, or the scroll of the help or a pane:
/// whichever the context has.
fn move(m: Model, ctx: Context, motion: Motion) -> Model {
  case ctx {
    keymap.StudyList ->
      Model(
        ..m,
        study_cursor: moved(m.study_cursor, list.length(today(m)), motion),
      )
    keymap.BrowseList ->
      Model(
        ..m,
        browse: Browse(
          ..m.browse,
          cursor: moved(m.browse.cursor, list.length(browse_refs(m)), motion),
        ),
      )
    keymap.QueueList ->
      Model(
        ..m,
        queue_cursor: moved(m.queue_cursor, list.length(queued(m)), motion),
      )
    keymap.ChooserList ->
      Model(
        ..m,
        chooser: option.map(m.chooser, fn(chooser) {
          let count = chooser_count(m, chooser)
          Chooser(
            ..chooser,
            cursor: { chooser.cursor + rows_of(motion) + count } % count,
          )
        }),
      )
    keymap.HelpOverlay ->
      Model(
        ..m,
        help: option.map(m.help, fn(at) { int.max(0, at + rows_of(motion)) }),
      )
    keymap.ConceptList ->
      Model(
        ..m,
        concepts: option.map(m.concepts, fn(cursor) {
          moved(cursor, list.length(group_concepts(m)), motion)
        }),
      )
    keymap.DrillCode(_, _)
    | keymap.DrillStep(_)
    | keymap.DrillQuiz
    | keymap.DrillSolutionOverEditor(_) -> scroll(m, rows_of(motion))
    _ -> m
  }
}

fn moved(cursor: Int, count: Int, motion: Motion) -> Int {
  let last = int.max(0, count - 1)
  case motion {
    keymap.Down -> int.min(last, cursor + 1)
    keymap.Up -> int.max(0, cursor - 1)
    keymap.Top -> 0
    keymap.Bottom -> last
    keymap.PageDown -> int.min(last, cursor + 10)
    keymap.PageUp -> int.max(0, cursor - 10)
  }
}

/// How far a motion scrolls.
fn rows_of(motion: Motion) -> Int {
  case motion {
    keymap.Down -> 1
    keymap.Up -> -1
    keymap.PageDown -> 10
    keymap.PageUp -> -10
    keymap.Top | keymap.Bottom -> 0
  }
}

fn submit_prompt(m: Model) -> Step {
  let line = string.trim(option.unwrap(m.prompt, ""))
  let m =
    Model(..m, prompt: None, history_at: -1, history: case line {
      "" -> m.history
      _ -> [line, ..list.filter(m.history, fn(h) { h != line })]
    })
  case line {
    "" -> #(m, [])
    _ ->
      case command.parse(line) {
        Ok(cmd) -> run_command(m, cmd)
        Error(reason) -> #(say(m, reason), [])
      }
  }
}

fn submit_login(m: Model) -> Step {
  case m.login {
    None -> #(m, [])
    Some(login) ->
      case login.on_password, login.email, login.password {
        False, _, _ -> #(
          Model(..m, login: Some(Login(..login, on_password: True))),
          [],
        )
        True, "", _ | True, _, "" -> #(say(m, "email and password, please"), [])
        True, email, password -> #(
          Model(..m, login: Some(Login(..login, busy: True))),
          [
            runtime.from_promise(
              fn() { store.login(string.trim(email), password) },
              LoggedIn,
            ),
          ],
        )
      }
  }
}

fn chooser_count(m: Model, chooser: Chooser) -> Int {
  case chooser.sessions {
    True -> list.length(track.all())
    False -> list.length(screens(m))
  }
}

fn choose(m: Model, chooser: Chooser, n: Int) -> Step {
  let m = Model(..m, chooser: None)
  case chooser.sessions {
    True -> run_command(m, command.SwitchClient(command.Index(n)))
    False -> run_command(m, command.SelectWindow(command.Index(n)))
  }
}

/// The drill under the browse window's cursor.
fn shown(m: Model) -> Result(ProblemRef, Nil) {
  list.drop(browse_refs(m), m.browse.cursor) |> list.first
}

/// The card under the queue window's cursor.
fn queued_here(m: Model) -> Result(wire.CardState, Nil) {
  list.drop(queued(m), m.queue_cursor) |> list.first
}

/// A window number without the prefix: say how it's done, as the status
/// line lists the windows by number.
fn window_hint(m: Model, n: Int) -> String {
  case list.find(screens(m), fn(open) { open.0 == n }) {
    Ok(#(_, name, to)) if to == m.screen -> "this is " <> name
    Ok(#(_, name, to)) -> window_keys(m, to) <> " opens " <> name
    Error(Nil) ->
      "no window "
      <> int.to_string(n)
      <> ": "
      <> keys.tmux_name(m.prefix_key)
      <> " w lists them"
  }
}

/// The keys that reach a screen, as the status line reads: `C-a 1`.
pub fn window_keys(m: Model, to: Screen) -> String {
  keys.tmux_name(m.prefix_key)
  <> case list.find(screens(m), fn(open) { open.2 == to }) {
    Ok(#(n, _, _)) -> " " <> int.to_string(n)
    Error(Nil) -> ""
  }
}

/// A daily limit this high is no limit at all.
pub const no_limit = 1000

/// New per day, `by` more or fewer. From no limit, down is 100; at 100, up
/// is no limit again.
fn step_new(s: wire.Settings, by: Int) -> wire.Settings {
  let n = case s.new_per_day >= no_limit, by < 0 {
    True, True -> 100
    True, False -> no_limit
    False, _ ->
      case s.new_per_day + by > 100 {
        True -> no_limit
        False -> int.max(0, s.new_per_day + by)
      }
  }
  wire.Settings(..s, new_per_day: n)
}

fn reviews_per_day(s: wire.Settings, n: Int) -> wire.Settings {
  wire.Settings(..s, reviews_per_day: int.clamp(n, 0, 5000))
}

/// The track's daily limits, for a guest: kept in the guest file with the
/// track, as the web keeps them. An account's are the server's, set on the web.
fn set_limits(m: Model, change: fn(wire.Settings) -> wire.Settings) -> Step {
  case m.shared.mode {
    web.Account(_) -> #(say(m, "signed in: the limits are set on the web"), [])
    web.Guest -> {
      let settings = change(m.shared.settings)
      let tracks = list.key_set(m.guest.tracks, m.shared.active_track, settings)
      let m =
        Model(..m, guest: store.Guest(..m.guest, tracks:))
        |> save_guest
        |> open_guest(m.shared.active_track)
      #(say(m, limits_text(settings)), [])
    }
  }
}

pub fn limits_text(s: wire.Settings) -> String {
  case s.new_per_day >= no_limit {
    True -> "no limit on new"
    False -> int.to_string(s.new_per_day) <> " new"
  }
  <> " and "
  <> int.to_string(s.reviews_per_day)
  <> " reviews a day"
}

fn load_stats(m: Model) -> Step {
  let name = m.shared.active_track
  case m.shared.mode {
    web.Guest -> #(
      Model(
        ..m,
        stats: Some(
          Ok(guest.stats(
            m.guest.local,
            name,
            now(),
            store.study_day(m.guest.account),
          )),
        ),
      ),
      [],
    )
    web.Account(token) -> #(Model(..m, stats: None), [
      runtime.from_promise(fn() { store.stats(token, name) }, StatsLoaded),
    ])
  }
}

fn enqueue(m: Model, refs: List(ProblemRef)) -> Step {
  case refs, m.shared.mode {
    [], _ -> #(say(m, "nothing left to add"), [])
    _, web.Guest -> {
      let #(local, _) = guest.enqueue(m.guest.local, refs, now())
      let m = Model(..m, guest: store.Guest(..m.guest, local:))
      let m = save_guest(m) |> open_guest(m.shared.active_track)
      #(say(m, plural(list.length(refs), "drill") <> " queued"), [])
    }
    _, web.Account(token) -> #(say(m, "queueing…"), [
      runtime.from_promise(fn() { store.add_cards(token, refs) }, QueueChanged),
    ])
  }
}

fn dequeue(m: Model, ref: ProblemRef) -> Step {
  case m.shared.mode {
    web.Guest -> {
      let #(local, removed, _) = guest.dequeue(m.guest.local, [ref])
      case removed {
        [] -> #(
          say(m, "reviewed cards stay in the queue; suspend them on the web"),
          [],
        )
        _ -> {
          let m = Model(..m, guest: store.Guest(..m.guest, local:))
          let m = save_guest(m) |> open_guest(m.shared.active_track)
          #(say(m, ref.title <> " removed"), [])
        }
      }
    }
    web.Account(token) -> #(m, [
      runtime.from_promise(
        fn() { store.remove_cards(token, [ref]) },
        QueueChanged,
      ),
    ])
  }
}

fn plural(n: Int, noun: String) -> String {
  int.to_string(n)
  <> " "
  <> noun
  <> case n {
    1 -> ""
    _ -> "s"
  }
}

// --- a sitting --------------------------------------------------------------------

fn start_sitting(m: Model, refs: List(ProblemRef), studying: Bool) -> Model {
  begin(m, refs, studying, None)
}

/// A sitting over `refs`, as a concept session when `session` is one.
fn begin(
  m: Model,
  refs: List(ProblemRef),
  studying: Bool,
  session: Option(Session),
) -> Model {
  let m = close_session(m)
  case refs {
    [] -> m
    [first, ..] ->
      case open_problem(m, first) {
        Ok(#(p, draft)) ->
          Model(
            ..m,
            sitting: Some(opened(
              m,
              Sitting(
                refs:,
                index: 0,
                studying:,
                ref: first,
                problem: p,
                draft:,
                run: web.RunIdle,
                run_id: 0,
                pane: CodePane,
                last_pane: PromptPane,
                zoomed: False,
                numbered: False,
                revealed: False,
                solution: best_solution(p),
                peeked: False,
                chosen: None,
                scroll: #(0, 0, 0),
                started_ms: sys.now_ms(),
                editing: None,
                term: None,
                // A phone has room for one pane: the prompt starts as its
                // one-line strip, `p` opens it.
                collapsed: on_a_phone(),
                graded: [],
                grading: False,
                done: False,
                returning: [],
                waiting: False,
                concept: session,
                chat: None,
                rating: None,
                talk: new_chat(Talking),
                talking: None,
                learning: None,
              ),
            )),
            last_screen: Some(m.screen),
            screen: screen.Drill,
          )
          |> start_learning
        Error(Nil) -> say(m, "can't find " <> first.title)
      }
  }
}

fn open_problem(m: Model, ref: ProblemRef) -> Result(#(Problem, String), Nil) {
  use p <- result.map(problems.find(ref.category, ref.subcategory, ref.title))
  let draft =
    web.assoc_get(m.shared.drafts, ref)
    |> result.lazy_or(fn() {
      option.to_result(option.map(p.check, fn(c) { c.starter }), Nil)
    })
    |> result.unwrap("")
  #(p, draft)
}

/// Next drill, or the summary after the last. `graded` is the grade just
/// recorded and the card it left, if one was.
fn advance(m: Model, graded: Option(#(fsrs.Rating, wire.CardState))) -> Model {
  advance_at(m, graded, sys.now_ms())
}

/// A card due back within this long of its grade returns to the sitting.
const comes_back_within_seconds = 3600

/// The next card at `now_ms`. A graded card due back soon joins `returning`;
/// a returning card whose time has come goes in ahead of the rest of the
/// list. With the list done and a card still to come back, the sitting waits.
fn advance_at(
  m: Model,
  graded: Option(#(fsrs.Rating, wire.CardState)),
  now_ms: Int,
) -> Model {
  let m = leave_learning(m)
  case m.sitting {
    None -> m
    Some(s) -> {
      let #(done, returning) = case graded {
        Some(#(rating, card)) -> {
          let seconds = fsrs.interval_seconds(card.card, m.shared.now)
          let returning = list.filter(s.returning, fn(r) { r.0 != s.ref })
          #(
            [#(s.ref, rating, seconds), ..s.graded],
            case s.studying && seconds < comes_back_within_seconds {
              True -> [#(s.ref, now_ms + seconds * 1000), ..returning]
              False -> returning
            },
          )
        }
        None -> #(s.graded, s.returning)
      }
      let #(ready, later) = list.partition(returning, fn(r) { r.1 <= now_ms })
      let ready =
        ready
        |> list.sort(fn(a, b) { int.compare(a.1, b.1) })
        |> list.map(fn(r) { r.0 })
      let next = s.index + 1
      let refs =
        list.flatten([list.take(s.refs, next), ready, list.drop(s.refs, next)])
      case list.drop(refs, next), later {
        [ref, ..], _ ->
          case open_problem(m, ref) {
            Ok(#(p, draft)) ->
              Model(
                ..m,
                sitting: Some(opened(
                  m,
                  Sitting(
                    ..s,
                    refs:,
                    index: next,
                    ref:,
                    problem: p,
                    draft:,
                    run: web.RunIdle,
                    // A run still out was the last drill's: its result is
                      // dropped.
                      run_id: s.run_id + 1,
                    pane: CodePane,
                    revealed: False,
                    solution: best_solution(p),
                    peeked: False,
                    chosen: None,
                    scroll: #(0, 0, 0),
                    started_ms: sys.now_ms(),
                    editing: None,
                    graded: done,
                    grading: False,
                    returning: later,
                    waiting: False,
                    rating: None,
                  ),
                )),
              )
              |> start_learning
            Error(Nil) -> m
          }
        [], [] ->
          Model(
            ..m,
            sitting: Some(
              Sitting(
                ..s,
                graded: done,
                grading: False,
                done: True,
                returning: [],
                waiting: False,
              ),
            ),
          )
        [], _ ->
          Model(
            ..m,
            sitting: Some(
              Sitting(
                ..s,
                graded: done,
                grading: False,
                returning: later,
                waiting: True,
              ),
            ),
          )
      }
    }
  }
}

/// The waiting sitting's next card and how many milliseconds until it.
pub fn next_back(s: Sitting, now_ms: Int) -> Option(#(ProblemRef, Int)) {
  s.returning
  |> list.sort(fn(a, b) { int.compare(a.1, b.1) })
  |> list.first
  |> option.from_result
  |> option.map(fn(r) { #(r.0, int.max(0, r.1 - now_ms)) })
}

/// The clock moved on: a waiting sitting takes its card back once it's due.
pub fn tick(m: Model, now_ms: Int) -> Model {
  case m.sitting {
    Some(s) if s.waiting ->
      case next_back(s, now_ms) {
        Some(#(_, 0)) -> {
          let m = advance_at(m, None, now_ms)
          // The card opened is on the drill window, wherever the user was.
          case m.screen {
            screen.Drill -> m
            _ -> say(m, "a card is back: " <> window_keys(m, screen.Drill))
          }
        }
        _ -> m
      }
    _ -> m
  }
}

/// How often to draw with nothing pressed, so the screen keeps up with the
/// clock: a waiting sitting's countdown each second, the study and queue
/// windows' due counts each minute.
pub fn refresh_ms(m: Model) -> Option(Int) {
  case m.sitting, m.screen {
    Some(Sitting(waiting: True, ..)), _ -> Some(1000)
    _, screen.Study | _, screen.Queue -> Some(60_000)
    _, _ -> None
  }
}

/// The last solution is the one to aim for; the earlier ones lead up to it.
fn best_solution(p: Problem) -> Int {
  int.max(0, list.length(p.solutions) - 1)
}

fn reveal(s: Sitting, on: Bool) -> Sitting {
  Sitting(..s, revealed: on, peeked: s.peeked || on, pane: CodePane)
}

/// The next or previous solution, round the end. A hidden one shows first.
fn step_solution(s: Sitting, by: Int) -> Sitting {
  let count = int.max(1, list.length(s.problem.solutions))
  let solution = case s.revealed {
    True -> { s.solution + by + count } % count
    False -> s.solution
  }
  let #(prompt, _, output) = s.scroll
  Sitting(..reveal(s, True), solution:, scroll: #(prompt, 0, output))
}

fn scroll(m: Model, by: Int) -> Model {
  with_sitting(m, fn(s) {
    let #(prompt, code, output) = s.scroll
    let bump = fn(n) { int.max(0, n + by) }
    Sitting(..s, scroll: case s.pane {
      PromptPane -> #(bump(prompt), code, output)
      CodePane -> #(prompt, bump(code), output)
      OutputPane -> #(prompt, code, bump(output))
    })
  })
}

/// The panes as `C-b q` numbers them: reading order.
pub fn panes(s: Sitting) -> List(Pane) {
  let all = case s.problem.check, s.problem.quiz {
    _, Some(_) -> [PromptPane, OutputPane]
    None, None -> [PromptPane, CodePane]
    Some(_), None -> [PromptPane, CodePane, OutputPane]
  }
  // Folded away, the prompt is a strip, not a pane.
  case s.collapsed {
    True -> list.filter(all, fn(pane) { pane != PromptPane })
    False -> all
  }
}

/// Folds the prompt away, or opens it again. Folded, the focus can't stay
/// on it.
fn toggle_prompt(s: Sitting) -> Sitting {
  let s = Sitting(..s, collapsed: !s.collapsed, numbered: False)
  let up = panes(s)
  case list.contains(up, s.pane), up {
    True, _ -> s
    False, [first, ..] -> Sitting(..s, pane: first, last_pane: s.pane)
    False, [] -> s
  }
}

fn select_pane(s: Sitting, target: command.PaneTarget) -> Sitting {
  let up = panes(s)
  let count = list.length(up)
  let index =
    list.index_map(up, fn(pane, i) { #(pane, i) })
    |> list.key_find(s.pane)
    |> result.unwrap(0)
  let at = fn(i) { list.drop(up, i) |> list.first |> result.unwrap(s.pane) }
  let to = case target {
    command.PaneNext -> at({ index + 1 } % count)
    command.PanePrevious -> at({ index - 1 + count } % count)
    command.PaneLast ->
      case list.contains(up, s.last_pane) {
        True -> s.last_pane
        False -> s.pane
      }
    command.PaneIndex(n) -> at(n)
    // The layout: prompt down the left, code above output on the right.
    command.Toward(command.Left) ->
      case list.contains(up, PromptPane) {
        True -> PromptPane
        False -> s.pane
      }
    command.Toward(command.Right) ->
      case s.pane {
        PromptPane -> at(1)
        other -> other
      }

    command.Toward(command.Up) ->
      case s.pane {
        OutputPane -> CodePane
        other -> other
      }
    command.Toward(command.Down) ->
      case s.pane, list.contains(up, OutputPane) {
        CodePane, True -> OutputPane
        other, _ -> other
      }
  }
  case to == s.pane {
    True -> Sitting(..s, numbered: False)
    False ->
      Sitting(..s, pane: to, last_pane: s.pane, numbered: False, zoomed: False)
  }
}

pub fn pane_name(pane: Pane) -> String {
  case pane {
    PromptPane -> "prompt"
    CodePane -> "code"
    OutputPane -> "output"
  }
}

fn extension(language: problem.Language) -> String {
  case language {
    problem.Python -> ".py"
    problem.TypeScript -> ".ts"
    problem.Gleam -> ".gleam"
    problem.Go -> ".go"
    problem.Elixir -> ".ex"
    problem.Haskell -> ".hs"
    problem.Ruby -> ".rb"
    problem.Concept | problem.Board -> ".txt"
  }
}

/// `$VISUAL`, `$EDITOR`, else the first of the usual ones that is installed.
pub fn editor() -> Result(String, Nil) {
  sys.env("VISUAL")
  |> result.lazy_or(fn() { sys.env("EDITOR") })
  |> result.lazy_or(fn() {
    list.find(["nvim", "vim", "vi", "nano", "micro", "hx"], sys.which)
  })
}

fn edit(m: Model, s: Sitting) -> Step {
  case editor() {
    Error(Nil) -> #(open_editor(m, s), [])
    Ok(program) -> {
      let name = "solution" <> extension(s.problem.language)
      case pty.available() {
        True -> {
          let dir = sys.temp_dir("gleamdrill-edit-")
          case embed(m, s, program, dir, dir <> "/" <> name) {
            Ok(step) -> step
            // It wouldn't start on a terminal of its own: the whole one.
            Error(reason) -> {
              sys.remove_dir(dir)
              suspend_editor(say(m, reason), program, name, s.draft)
            }
          }
        }
        False -> suspend_editor(m, program, name, s.draft)
      }
    }
  }
}

/// The editor in the code pane, on a terminal the pane's size, editing the
/// draft in `file`. Its exit comes back as `TermExited`.
fn embed(
  m: Model,
  s: Sitting,
  program: String,
  dir: String,
  file: String,
) -> Result(Step, String) {
  let s =
    Sitting(
      ..s,
      pane: CodePane,
      last_pane: s.pane,
      revealed: False,
      numbered: False,
    )
  case sys.write_file(file, s.draft) {
    Error(reason) -> Error(reason)
    Ok(Nil) -> {
      let body = window_body()
      let inner =
        list.key_find(layout(m, s, body).panes, CodePane)
        |> result.map(term_area)
        |> result.unwrap(geometry.rect_new(0, 0, 80, 24))
      // nvim writes its buffer here on every change, so the coach sees the
      // code as it is typed, not only on `:w`.
      let live = case coach.is_off(m.coach) {
        True -> []
        False -> coach.live_args(program, dir <> "/.live")
      }
      case
        pty.spawn_editor_with(
          program,
          live,
          file,
          cwd: dir,
          cols: inner.size.width,
          rows: inner.size.height,
          on_exit: fn(id, code) { runtime.send(TermExited(id, code)) },
        )
      {
        Ok(id) -> {
          let name =
            string.split(program, " ")
            |> list.first
            |> result.unwrap(program)
            |> string.split("/")
            |> list.last
            |> result.unwrap(program)
          let live = case live {
            [] -> ""
            _ -> dir <> "/.live"
          }
          let s = Sitting(..s, term: Some(Term(id:, dir:, file:, name:, live:)))
          Ok(#(Model(..m, sitting: Some(s)), []))
        }
        Error(reason) -> Error(reason)
      }
    }
  }
}

/// The editor on the whole terminal, the app waiting behind it: where no
/// terminal can be made for the pane.
fn suspend_editor(
  m: Model,
  program: String,
  name: String,
  draft: String,
) -> Step {
  #(m, [
    runtime.suspend(
      fn() {
        let dir = sys.temp_dir("gleamdrill-edit-")
        let file = dir <> "/" <> name
        let _ = sys.write_file(file, draft)
        let result = case sys.run_interactive(program, file) {
          Ok(_) ->
            sys.read_file(file) |> result.replace_error("the edit was lost")
          Error(reason) -> Error(reason)
        }
        sys.remove_dir(dir)
        result
      },
      EditorClosed,
    ),
  ])
}

/// The draft as the editor in the pane last saved it, with the editor left
/// running.
fn synced(m: Model) -> Step {
  case m.sitting {
    Some(Sitting(term: Some(t), ..)) ->
      case sys.read_file(t.file) {
        Ok(text) -> edited(m, text)
        Error(Nil) -> #(m, [])
      }
    _ -> #(m, [])
  }
}

/// Puts the editor in the pane away, keeping what it last saved (`:w`) as
/// the draft, then does `then`: for whatever leaves the drill.
fn settled(m: Model, then: fn(Model) -> Step) -> Step {
  case m.sitting {
    Some(Sitting(term: Some(t), ..)) -> {
      let #(m, effects) = synced(m)
      pty.kill(t.id)
      sys.remove_dir(t.dir)
      let m = with_sitting(m, fn(s) { Sitting(..s, term: None) })
      let #(m, more) = then(m)
      #(m, list.append(effects, more))
    }
    _ -> then(m)
  }
}

// --- the drill's layout -----------------------------------------------------------

/// Where the screens draw: the terminal less its top row (the tab bar) and
/// its bottom row (the key bar).
pub fn body(screen: Rect) -> Rect {
  geometry.rect_new(
    screen.position.x,
    screen.position.y + 1,
    screen.size.width,
    int.max(0, screen.size.height - 2),
  )
}

/// Whether the terminal is a phone's width now.
fn on_a_phone() -> Bool {
  sys.window_size().0 < phone_width
}

/// The body of the terminal as it is now.
fn window_body() -> Rect {
  let #(cols, rows) = sys.window_size()
  body(geometry.rect_new(0, 0, cols, rows))
}

/// Narrower than this (a phone's Termux), the drill shows one pane at a
/// time, with tabs, and starts with the prompt folded to a strip.
pub const phone_width = 60

/// From this width the drill's code is beside the prompt and the output
/// stacked in one column; narrower, they sit side by side under it.
pub const beside_width = 90

/// From this width the prompt, the code and the output are three columns.
pub const wide_width = 120

/// The prompt's reading width, at most.
pub const prompt_width = 70

/// The drill's width at most; on a wider screen it is centred.
pub const drill_width = 240

/// The output pane's height, border and all: a few lines of a run's report,
/// with the rest of the column for the code.
pub const output_rows = 9

/// Where the drill's parts go in `area`: the folded prompt's strip, the
/// tabs of a narrow screen, each pane shown, the coach's strip under the
/// code, and the talk box while it is open.
pub type DrillLayout {
  DrillLayout(
    strip: Option(Rect),
    tabs: Option(Rect),
    panes: List(#(Pane, Rect)),
    coach: Option(Rect),
    talk: Option(Rect),
  )
}

/// The coach's strip, in rows, under the code pane.
pub const coach_rows = 3

/// The layout as drawn: with the coach's strip where the coach is on and
/// the drill has code to run, and on a concept's step, coach or none, for
/// its help level.
pub fn layout(m: Model, s: Sitting, area: Rect) -> DrillLayout {
  let step = option.is_some(s.concept) && option.is_some(s.problem.check)
  case talk_open(s) {
    True -> talk_layout(s, area)
    False ->
      drill_layout_with(s, area, fn(width, height) {
        case coached(m, s) || step {
          True -> strip_height(m, s, width, height)
          False -> 0
        }
      })
  }
}

/// The talk box is open and drawn: nothing that takes its keys first (the
/// check before the code, a follow-up on offer, a rating) is up.
pub fn talk_open(s: Sitting) -> Bool {
  case s {
    Sitting(talking: None, ..)
    | Sitting(chat: Some(_), ..)
    | Sitting(done: True, ..)
    | Sitting(waiting: True, ..)
    | Sitting(concept: Some(Session(asking: True, ..)), ..)
    | Sitting(concept: Some(Session(leaving: True, ..)), ..)
    | Sitting(concept: Some(Session(offer: Offered(..), ..)), ..) -> False
    _ -> True
  }
}

/// With the talk box open, it takes the place of the output pane and the
/// coach's strip, and the code pane stays. Beside the code (80 columns and
/// up to 120 and wider) the box is the output pane; under it, the box is
/// the band from the strip's rows down, across the code's width. Where one
/// pane is shown (a phone, or zoomed), the code keeps the top and the box
/// has the rest, the tabs' row with it.
fn talk_layout(s: Sitting, area: Rect) -> DrillLayout {
  let base = base_layout(s, area)
  let code = list.key_find(base.panes, CodePane)
  let output = list.key_find(base.panes, OutputPane)
  case base.panes, code, output {
    [#(shown, rect)], _, _ -> {
      let rect = case base.tabs {
        Some(tabs) ->
          geometry.rect_new(
            rect.position.x,
            tabs.position.y,
            rect.size.width,
            rect.size.height + tabs.size.height,
          )
        None -> rect
      }
      let pane = case list.contains(panes(s), CodePane) {
        True -> CodePane
        False -> shown
      }
      let h = rect.size.height
      let top = int.clamp(h * 2 / 5, min: int.min(5, h), max: int.max(0, h - 5))
      let #(upper, box) = split_rows(rect, top)
      DrillLayout(..base, tabs: None, panes: [#(pane, upper)], talk: Some(box))
    }
    _, Ok(c), Ok(o) ->
      case o.position.y >= c.position.y + c.size.height {
        // The output under the code: the box from the strip's rows down.
        True -> {
          let keep = int.max(6, c.size.height - coach_rows)
          let keep = int.min(keep, c.size.height)
          let #(upper, _) = split_rows(c, keep)
          let bottom = o.position.y + o.size.height
          let box =
            geometry.rect_new(
              c.position.x,
              c.position.y + keep,
              c.size.width,
              bottom - c.position.y - keep,
            )
          let others =
            list.filter(base.panes, fn(pair) {
              pair.0 != CodePane
              && pair.1.position.y + pair.1.size.height <= box.position.y
            })
          DrillLayout(
            ..base,
            panes: list.append(others, [#(CodePane, upper)]),
            talk: Some(box),
          )
        }
        // Beside the code: the box is the output pane.
        False ->
          DrillLayout(
            ..base,
            panes: list.filter(base.panes, fn(pair) { pair.0 != OutputPane }),
            talk: Some(o),
          )
      }
    // No output pane (no check to run): the box is the bottom of the area.
    _, _, _ -> {
      let h = area.size.height
      let #(_, box) = split_rows(area, int.max(0, h - int.min(h, 10)))
      DrillLayout(..base, talk: Some(box))
    }
  }
}

/// `rect` cut after its first `rows` rows: the top and the rest.
fn split_rows(rect: Rect, rows: Int) -> #(Rect, Rect) {
  let rows = int.clamp(rows, min: 0, max: rect.size.height)
  #(
    geometry.rect_new(rect.position.x, rect.position.y, rect.size.width, rows),
    geometry.rect_new(
      rect.position.x,
      rect.position.y + rows,
      rect.size.width,
      rect.size.height - rows,
    ),
  )
}

/// The strip's long text, when it shows one: the follow-up on offer, or
/// the coach's reply on screen.
pub fn strip_text(m: Model, s: Sitting) -> Option(String) {
  case s.concept, coach.shown(m.coach) {
    Some(Session(offer: Offered(ask:, ..), ..)), _ ->
      Some("follow-up · " <> ask)
    Some(Session(offer: Choosing(..), ..)), _ -> None
    _, Some(said) ->
      Some(
        case said.reply.line {
          Some(n) -> "line " <> int.to_string(n) <> " · "
          None -> ""
        }
        <> said.reply.text
        <> case said.stale {
          True -> " (about older code)"
          False -> ""
        },
      )
    _, None -> None
  }
}

/// The strip's rows in a code pane `width` by `height`: its title and the
/// text wrapped, at least `coach_rows` and at most the larger of 6 and a
/// third of the pane (a longer text is paged with `h`).
pub fn strip_height(m: Model, s: Sitting, width: Int, height: Int) -> Int {
  let cap = int.max(6, height / 3)
  case strip_text(m, s) {
    None -> coach_rows
    Some(text) ->
      int.clamp(
        1 + list.length(etext.wrap(text, int.max(1, width - 2))),
        min: coach_rows,
        max: cap,
      )
  }
}

/// The strip's text in pages for a strip `area`: every page but the last
/// ends with "… h more".
pub fn strip_pages(m: Model, s: Sitting, area: Rect) -> List(List(String)) {
  case strip_text(m, s) {
    None -> []
    Some(text) ->
      coach.pages(
        text,
        area.size.width - 2,
        area.size.height - 1,
        "… " <> coach_key(m, keymap.CoachMore) <> " more",
      )
  }
}

/// The page of the strip's text up now.
pub fn strip_page(m: Model, s: Sitting, area: Rect) -> List(String) {
  case strip_pages(m, s, area) {
    [] -> []
    pages ->
      list.drop(pages, m.coach.page % list.length(pages))
      |> list.first
      |> result.unwrap([])
  }
}

/// `h`: the next page of a reply too long for the strip, round to the
/// first.
fn more_of_reply(m: Model) -> Model {
  case m.sitting {
    Some(s) -> {
      let body = window_body()
      case layout(m, s, body).coach {
        Some(area) ->
          case list.length(strip_pages(m, s, area)) > 1 {
            True -> Model(..m, coach: coach.next_page(m.coach))
            False ->
              say(
                m,
                "the whole reply is shown ("
                  <> coach_key(m, keymap.CoachBack)
                  <> ": earlier hints)",
              )
          }
        None -> m
      }
    }
    None -> m
  }
}

/// Whether the coach watches this drill: it is on, and the drill has a
/// check to run (not a quiz, not a reveal-only drill).
pub fn coached(m: Model, s: Sitting) -> Bool {
  !coach.is_off(m.coach)
  && option.is_some(s.problem.check)
  && s.problem.quiz == None
}

pub fn drill_layout(s: Sitting, area: Rect) -> DrillLayout {
  drill_layout_with(s, area, fn(_, _) { 0 })
}

/// The code pane gives up its bottom rows to the coach's strip: as many as
/// `want` asks for a pane its width and height, keeping 6 for the code
/// (and none when it can't spare `coach_rows`). The output pane keeps its
/// size.
pub fn drill_layout_with(
  s: Sitting,
  area: Rect,
  want: fn(Int, Int) -> Int,
) -> DrillLayout {
  let DrillLayout(strip: top, tabs:, panes:, coach: _, talk: _) =
    base_layout(s, area)
  let #(coach, panes) =
    list.map_fold(panes, None, fn(found, pair) {
      let strip = case pair {
        #(CodePane, rect) ->
          int.min(want(rect.size.width, rect.size.height), rect.size.height - 6)
        _ -> 0
      }
      case pair {
        #(CodePane, rect) if strip >= coach_rows -> {
          let code =
            geometry.rect_new(
              rect.position.x,
              rect.position.y,
              rect.size.width,
              rect.size.height - strip,
            )
          let below =
            geometry.rect_new(
              rect.position.x,
              rect.position.y + rect.size.height - strip,
              rect.size.width,
              strip,
            )
          #(Some(below), #(CodePane, code))
        }
        _ -> #(found, pair)
      }
    })
  DrillLayout(strip: top, tabs:, panes:, coach:, talk: None)
}

fn base_layout(s: Sitting, area: Rect) -> DrillLayout {
  let up = panes(s)
  let phone = area.size.width < phone_width
  let #(strip, area) = case s.collapsed && !s.zoomed {
    True -> #(Some(top_row(area)), below_top(area))
    False -> #(None, area)
  }
  let #(tabs, area) = case phone && !s.zoomed {
    True -> #(Some(top_row(area)), below_top(area))
    False -> #(None, area)
  }
  // A phone's screen holds one pane: the rest are a tab away.
  let shown = case s.zoomed || phone {
    True -> [#(s.pane, area)]
    False -> {
      let area = centred(area, drill_width)
      let w = area.size.width
      case w >= wide_width, w >= beside_width {
        True, _ -> columns(up, area)
        False, True -> beside(up, area)
        False, False -> below(up, area)
      }
    }
  }
  DrillLayout(strip:, tabs:, panes: shown, coach: None, talk: None)
}

/// `area` at most `width` wide, centred in it.
pub fn centred(area: Rect, width: Int) -> Rect {
  case area.size.width > width {
    False -> area
    True ->
      geometry.rect_new(
        area.position.x + { area.size.width - width } / 2,
        area.position.y,
        width,
        area.size.height,
      )
  }
}

/// A column's share of `width`: `percent` of it, kept between `least` and
/// `most`.
fn share(width: Int, percent: Int, least: Int, most: Int) -> Int {
  int.clamp(width * percent / 100, min: least, max: most)
}

/// Wide: each pane a column, the prompt at a reading width, the output a
/// column of its own and the code the rest.
fn columns(up: List(Pane), area: Rect) -> List(#(Pane, Rect)) {
  let w = area.size.width
  let side = share(w, 28, 30, prompt_width)
  let output = share(w, 28, 30, 60)
  case up {
    [PromptPane, CodePane, OutputPane] -> {
      let assert [p, c, o] =
        geometry.split(Horizontal, area, [Length(side), Fill, Length(output)])
      [#(PromptPane, p), #(CodePane, c), #(OutputPane, o)]
    }
    [CodePane, OutputPane] -> {
      let assert [c, o] =
        geometry.split(Horizontal, area, [Fill, Length(output)])
      [#(CodePane, c), #(OutputPane, o)]
    }
    [PromptPane, other] -> {
      let assert [p, r] =
        geometry.split(Horizontal, area, [
          Length(int.min(prompt_width, w / 2)),
          Fill,
        ])
      [#(PromptPane, p), #(other, r)]
    }
    _ -> single(up, area)
  }
}

/// Between: the code has the right and the whole height; the prompt and
/// the output are stacked in a column on its left.
fn beside(up: List(Pane), area: Rect) -> List(#(Pane, Rect)) {
  let w = area.size.width
  let side = share(w, 40, 32, 48)
  case up {
    [PromptPane, CodePane, OutputPane] -> {
      let assert [left, c] =
        geometry.split(Horizontal, area, [Length(side), Fill])
      let assert [p, o] =
        geometry.split(Vertical, left, [Fill, Length(left.size.height / 2)])
      [#(PromptPane, p), #(CodePane, c), #(OutputPane, o)]
    }
    [CodePane, OutputPane] -> stacked(area)
    [PromptPane, other] -> {
      let assert [p, r] = geometry.split(Horizontal, area, [Length(side), Fill])
      [#(PromptPane, p), #(other, r)]
    }
    _ -> single(up, area)
  }
}

/// Narrow: the code across the top; the prompt and the output side by
/// side under it.
fn below(up: List(Pane), area: Rect) -> List(#(Pane, Rect)) {
  let h = area.size.height
  let under = int.clamp(h * 2 / 5, min: 6, max: 12)
  case up {
    [PromptPane, CodePane, OutputPane] -> {
      let assert [c, bottom] =
        geometry.split(Vertical, area, [Fill, Length(int.min(under, h / 2))])
      let assert [p, o] =
        geometry.split(Horizontal, bottom, [Percentage(50), Fill])
      [#(PromptPane, p), #(CodePane, c), #(OutputPane, o)]
    }
    [CodePane, OutputPane] -> stacked(area)
    [PromptPane, other] -> {
      let assert [p, r] =
        geometry.split(Horizontal, area, [Percentage(50), Fill])
      [#(PromptPane, p), #(other, r)]
    }
    _ -> single(up, area)
  }
}

/// The code over the output, which keeps its few rows (on a short screen,
/// half).
fn stacked(area: Rect) -> List(#(Pane, Rect)) {
  let height = int.min(output_rows, area.size.height / 2)
  let assert [code, output] =
    geometry.split(Vertical, area, [Fill, Length(height)])
  [#(CodePane, code), #(OutputPane, output)]
}

fn single(up: List(Pane), area: Rect) -> List(#(Pane, Rect)) {
  case up {
    [only] -> [#(only, area)]
    _ -> []
  }
}

fn top_row(area: Rect) -> Rect {
  geometry.rect_new(area.position.x, area.position.y, area.size.width, 1)
}

fn below_top(area: Rect) -> Rect {
  geometry.rect_new(
    area.position.x,
    area.position.y + 1,
    area.size.width,
    int.max(0, area.size.height - 1),
  )
}

/// Inside a pane's border: where the editor's terminal goes.
pub fn term_area(pane: Rect) -> Rect {
  geometry.rect_new(
    pane.position.x + 1,
    pane.position.y + 1,
    int.max(0, pane.size.width - 2),
    int.max(0, pane.size.height - 2),
  )
}

fn open_editor(m: Model, s: Sitting) -> Model {
  let indent = case s.problem.language {
    problem.Python -> "    "
    _ -> "  "
  }
  with_sitting(m, fn(s) {
    Sitting(
      ..s,
      editing: Some(editor.new(s.draft, indent)),
      pane: CodePane,
      revealed: False,
    )
  })
}

/// Closes the built-in editor, if open, and saves what it holds as the draft.
fn close_editor(m: Model) -> Step {
  case m.sitting {
    Some(Sitting(editing: Some(e), ..)) ->
      with_sitting(m, fn(s) { Sitting(..s, editing: None) })
      |> edited(editor.text(e))
    _ -> #(m, [])
  }
}

fn edited(m: Model, text: String) -> Step {
  case m.sitting {
    None -> #(m, [])
    Some(s) if text == s.draft -> #(m, [])
    Some(s) -> {
      let ref = s.ref
      let m =
        with_sitting(m, fn(s) { Sitting(..s, draft: text) })
        |> fn(m) {
          Model(
            ..m,
            shared: web.Model(
              ..m.shared,
              drafts: web.assoc_put(m.shared.drafts, ref, text),
            ),
          )
        }
      case m.shared.mode {
        web.Guest -> {
          let local = guest.put_draft(m.guest.local, ref, text)
          #(save_guest(Model(..m, guest: store.Guest(..m.guest, local:))), [])
        }
        web.Account(token) -> #(m, [
          runtime.from_promise(
            fn() { store.put_draft(token, ref, text) },
            DraftSaved,
          ),
        ])
      }
    }
  }
}

fn start_run(m: Model, s: Sitting) -> Step {
  case s.problem.check, s.run {
    // One at a time: Gleam runs share one project directory.
    _, web.Running(_, _) -> #(say(m, "still running"), [])
    None, _ -> #(
      say(
        m,
        "nothing to run: "
          <> keymap.key_for(
          keymap.DrillCode(False, False),
          m.prefix_key,
          keymap.ToggleSolution,
        )
          <> " shows the solution",
      ),
      [],
    )
    Some(check), _ -> {
      let id = s.run_id + 1
      let stdout = case s.run {
        web.Ran(_, stdout) -> stdout
        _ -> ""
      }
      let language = s.problem.language
      let auth = token(m)
      let draft = s.draft
      #(
        with_sitting(m, fn(s) {
          Sitting(..s, run: web.Running(id, stdout), run_id: id)
        }),
        [
          runtime.from_promise(
            fn() { run.run(language, auth, draft, check.harness) },
            fn(state) { RunFinished(id, state) },
          ),
        ],
      )
    }
  }
}

/// The interval each grade would give, as the web's grade bar shows it.
pub fn grade_hint(m: Model, s: Sitting, rating: fsrs.Rating) -> Int {
  let card = case web.card_for(m.shared, s.ref) {
    Some(state) -> state.card
    None -> fsrs.new_card(m.shared.now)
  }
  let moment = now()
  fsrs.review(card, rating, moment, m.shared.settings.scheduler, 0.0)
  |> fsrs.interval_seconds(moment)
}

/// A track's drill rated 0-10: the picker goes, and the rating's grade is
/// recorded as `1`-`4` once were.
fn rate_drill(m: Model, score: Int) -> Step {
  use m <- settled(m)
  let m = with_sitting(m, fn(s) { Sitting(..s, rating: None) })
  let m = finish_learning(m, Some(score))
  in_sitting(m, grade(m, _, grade_of_score(score)))
}

/// The grade a 0-10 rating of a drill gives: 0-3 again, 4-5 hard, 6-8
/// good, 9-10 easy. Out of range reads as the nearest end.
pub fn grade_of_score(score: Int) -> fsrs.Rating {
  case score {
    _ if score <= 3 -> fsrs.Again
    _ if score <= 5 -> fsrs.Hard
    _ if score <= 8 -> fsrs.Good
    _ -> fsrs.Easy
  }
}

fn grade(m: Model, s: Sitting, rating: fsrs.Rating) -> Step {
  case s.grading {
    True -> #(m, [])
    False -> {
      let review =
        wire.Review(
          problem: s.ref,
          rating:,
          duration_ms: Some(sys.now_ms() - s.started_ms),
          auto_failed: False,
          revealed: s.revealed || s.peeked,
          practice: !s.studying,
          recall: False,
          mode: wire.Free,
        )
      case m.shared.mode {
        web.Guest -> {
          let moment = now()
          let day = store.study_day(m.guest.account)
          let #(local, card) =
            guest.record(
              m.guest.local,
              m.shared.settings,
              review,
              moment,
              day.index,
              sys.random_float(),
            )
          let m =
            Model(..m, guest: store.Guest(..m.guest, local:)) |> save_guest
          let shared =
            web.Model(
              ..m.shared,
              now: moment,
              cards: common.fold_card(m.shared, m.shared.cards, card),
              // The review took the draft with it, as on the web: a card
              // that comes back starts from the starter again.
              drafts: guest.drop_draft(m.shared.drafts, s.ref),
              today: guest.today(
                local,
                m.shared.active_track,
                m.shared.settings,
                moment,
                day,
              ),
            )
          #(advance(Model(..m, shared:), Some(#(rating, card))), [])
        }
        web.Account(token) -> #(
          with_sitting(m, fn(s) { Sitting(..s, grading: True) }),
          [
            runtime.from_promise(
              fn() { store.review(token, review) },
              fn(result) { Graded(rating, result) },
            ),
          ],
        )
      }
    }
  }
}

// --- the coach --------------------------------------------------------------------
//
// `coach.gleam` decides; these apply its decisions to the model and do the
// side effects (the process, the record). Nothing here waits on the coach:
// a turn is written to its stdin and its reply comes back as `CoachReplied`.

/// The sitting the coach is watching now, if it is watching one: a drill
/// with code to run, up and not over.
fn watched(m: Model) -> Option(Sitting) {
  case m.sitting {
    Some(Sitting(concept: Some(Session(asking: True, ..)), ..)) -> None
    Some(s) if !s.done && !s.waiting ->
      case coached(m, s) {
        True -> Some(s)
        False -> None
      }
    _ -> None
  }
}

/// Every frame: the drill it watches, the code as it is now, a turn that
/// took too long, the process, and an automatic turn if one is due. True
/// when what the strip shows changed.
fn coach_tick(m: Model, now: Int) -> #(Model, Bool) {
  // The strip's light goes out after its time, wherever the learner is.
  let faded = Model(..m, coach: coach.fade(m.coach, now))
  let lit = coach.flashing(faded.coach) != coach.flashing(m.coach)
  let m = faded
  case coach.is_off(m.coach) || m.quit, watched(m) {
    True, _ | False, None -> #(m, lit)
    False, Some(s) -> {
      let before = m.coach
      let m = Model(..m, coach: on_drill_coach(m.coach, s, now))
      let m = Model(..m, coach: look(m.coach, s, now))
      let m = case coach.timed_out(m.coach, now) {
        True -> {
          stop_process(m.coach)
          Model(..m, coach: coach.failed(m.coach, "no reply in 45 s", now))
        }
        False -> m
      }
      let m = coach_step(m, s, now)
      #(m, lit || shows(before) != shows(m.coach))
    }
  }
}

/// What the strip draws from, to tell whether a frame is due.
fn shows(c: coach.Coach) -> #(Bool, Int, Int, Bool, Bool) {
  #(coach.thinking(c), list.length(c.said), c.back, c.muted, coach.given_up(c))
}

/// A new drill: the coach starts over on it, in a fresh process.
fn on_drill_coach(c: coach.Coach, s: Sitting, now: Int) -> coach.Coach {
  let id = coach.drill_id(s.problem.title, s.problem.language)
  let concept = brief(s)
  let c = with_help(c, s)
  case c.drill == Some(id) && c.concept == concept {
    True -> c
    False -> {
      let c = case c.process {
        coach.Running(_) -> {
          stop_process(c)
          coach.Coach(..c, process: coach.NotStarted)
        }
        _ -> c
      }
      coach.for_drill(c, id, current_code(s), now, concept)
    }
  }
}

/// The concept session the drill is a step of, as the coach is told it.
fn brief(s: Sitting) -> Option(coach.Brief) {
  case s.concept, s.learning {
    Some(session), _ ->
      Some(coach.Brief(
        id: session.id,
        title: session.title,
        summary: session.summary,
        step: s.index + 1,
        of: list.length(s.refs),
        record: session.record,
        memory: session.memory,
      ))
    None, Some(learning) ->
      Some(coach.Brief(
        id: learning.id,
        title: learning.title,
        summary: learning.summary,
        step: 0,
        of: 0,
        record: learning.record,
        memory: learning.memory,
      ))
    None, None -> None
  }
}

/// The code as the learner has it now: nvim's live buffer, another editor's
/// last save, the built-in editor's text, or the draft.
fn current_code(s: Sitting) -> String {
  case s.term, s.editing {
    Some(t), _ ->
      case t.live != "" && sys.exists(t.live) {
        True -> sys.read_file(t.live) |> result.unwrap(s.draft)
        False -> sys.read_file(t.file) |> result.unwrap(s.draft)
      }
    None, Some(e) -> editor.text(e)
    None, None -> s.draft
  }
}

/// Looks at the code at most every `coach.look_ms`, reading a file only
/// when its stamp changed.
fn look(c: coach.Coach, s: Sitting, now: Int) -> coach.Coach {
  case now - c.looked_at >= coach.look_ms {
    False -> c
    True -> {
      let c = coach.Coach(..c, looked_at: now)
      case s.term, s.editing {
        Some(t), _ -> {
          let file = case t.live != "" && coach.stamp(t.live) != "" {
            True -> t.live
            False -> t.file
          }
          let stamp = file <> "@" <> coach.stamp(file)
          case stamp == c.stamp {
            True -> c
            False ->
              case sys.read_file(file) {
                Ok(text) -> coach.saw(coach.Coach(..c, stamp:), text, now)
                Error(Nil) -> c
              }
          }
        }
        None, Some(e) -> coach.saw(c, editor.text(e), now)
        None, None -> coach.saw(c, s.draft, now)
      }
    }
  }
}

/// Starts the process if it should be running, then sends the turn that is
/// due, if one is.
fn coach_step(m: Model, s: Sitting, now: Int) -> Model {
  let c = with_help(m.coach, s)
  let c = case coach.should_start(c, now), coach_route(m, s) {
    False, _ | True, Error(Nil) -> c
    True, Ok(remote) -> {
      let cwd = case c.cwd {
        "" -> sys.temp_dir("gleamdrill-coach-")
        cwd -> cwd
      }
      case
        coach.start(
          c,
          cwd,
          remote,
          fn(id, text, is_error) {
            runtime.send(CoachReplied(id, text, is_error))
          },
          fn(id, code, stderr) { runtime.send(CoachExited(id, code, stderr)) },
        )
      {
        Ok(id) ->
          coach.Coach(..c, cwd:, process: coach.Running(id), primed: False)
        Error(reason) -> coach.failed(coach.Coach(..c, cwd:), reason, now)
      }
    }
  }
  case c.process, coach.due(c, now) {
    coach.Running(id), Some(reason) -> {
      let turn =
        coach.Turn(
          reason:,
          first: !c.primed,
          problem: s.problem,
          code: c.code,
          previous: c.sent_code,
          run: case c.run_news, c.primed {
            Some(news), _ -> Some(news)
            None, False -> coach.run_text(s.run)
            None, True -> None
          },
          record: c.record,
          concept: c.concept,
          help: c.help,
          first_question: case s.chat {
            Some(chat) -> !list.any(chat.said, fn(said) { !said.0 })
            None -> True
          },
          repeat: coach.repeated(c),
        )
      case coach.send_turn(id, reason, coach.turn_text(turn)) {
        True -> {
          coach.log_turn(c, reason, c.code)
          Model(..m, coach: coach.sent(c, reason, now))
        }
        False -> Model(..m, coach: coach.failed(c, "its input closed", now))
      }
    }
    _, _ -> Model(..m, coach: c)
  }
}

/// Where a concept step's coach runs (v1.3): in coachd when it is ready and
/// runs coaches, else here; Error(Nil) while coachd is starting (it waits).
fn coach_route(m: Model, s: Sitting) -> Result(Option(coach.Remote), Nil) {
  case s.concept, s.learning {
    None, Some(learning) ->
      coachd.coach_route(m.coachd)
      |> result.map(
        option.map(_, fn(daemon) {
          coach.Remote(
            daemon:,
            concept: learning.id,
            stem: learning.stem,
            session: learning_key(learning),
          )
        }),
      )
    None, None -> Ok(None)
    Some(session), _ ->
      coachd.coach_route(m.coachd)
      |> result.map(
        option.map(_, fn(daemon) {
          coach.Remote(
            daemon:,
            concept: session.id,
            stem: stem_of(s, session),
            session: int.to_string(session.started),
          )
        }),
      )
  }
}

/// The ask key: a turn now, or as soon as the one out is answered.
fn coach_ask(m: Model) -> Model {
  case coach.is_off(m.coach), watched(m) {
    True, _ ->
      say(m, "the coach is off (GLEAMDRILL_COACH=0, or no claude on the PATH)")
    False, None -> say(m, "the coach watches drills with code to run")
    False, Some(s) -> {
      let now = sys.now_ms()
      let c = on_drill_coach(m.coach, s, now)
      // The code as it is this moment, not as last looked at.
      let c = coach.saw(coach.Coach(..c, looked_at: 0), current_code(s), now)
      let c = case coach.given_up(c) {
        // Asking is a reason to try again.
        True -> coach.Coach(..c, failures: 0)
        False -> c
      }
      let c = case c.process {
        coach.Failed(_, reason) ->
          coach.Coach(..c, process: coach.Failed(0, reason))
        _ -> c
      }
      coach_step(Model(..m, coach: coach.want(c, coach.Asked)), s, now)
    }
  }
}

fn coach_replied(m: Model, id: Int, text: String, is_error: Bool) -> Model {
  case m.coach.process {
    coach.Running(current) if current == id -> {
      let now = sys.now_ms()
      let c = m.coach
      let took = case c.in_flight {
        Some(flight) -> now - flight.sent_at
        None -> 0
      }
      let m = case c.in_flight, is_error, coach.parse_reply(text) {
        Some(coach.InFlight(reason: coach.Clarify(_), ..)), _, _ ->
          chat_answered(m, text, is_error, took)
        Some(coach.InFlight(reason: coach.Talk(_) as reason, ..)), _, _ ->
          talk_answered(m, reason, text, is_error, took)
        Some(coach.InFlight(reason:, ..)), False, Ok(reply) -> {
          let c = coach.answered(c, reply, now)
          // A hint nobody asked for lights the strip up, so it is seen.
          let c = case reason, reply.kind {
            coach.Idle, coach.Hint | coach.Idle, coach.Mistake ->
              coach.flash(c, now)
            _, _ -> c
          }
          let stale = case coach.shown(c) {
            Some(said) if said.at == now -> said.stale
            _ -> False
          }
          coach.log_reply(c, reply, took, stale)
          Model(..m, coach: c) |> hinted(reason, reply) |> told(reply)
        }
        None, False, Ok(reply) -> {
          let c = coach.answered(c, reply, now)
          coach.log_reply(c, reply, took, False)
          Model(..m, coach: c) |> told(reply)
        }
        _, True, _ -> {
          coach.log_here(c, "failed", [
            #("text", json.string(string.slice(text, 0, 300))),
          ])
          Model(..m, coach: coach.lost(c))
          |> say("coach: " <> string.slice(text, 0, 120))
        }
        _, False, Error(Nil) -> {
          coach.log_here(c, "unreadable", [
            #("text", json.string(string.slice(text, 0, 300))),
          ])
          Model(..m, coach: coach.lost(c))
        }
      }
      // A turn that waited for this one goes now.
      case watched(m) {
        Some(s) -> coach_step(m, s, now)
        None -> m
      }
    }
    // An old process's last word.
    _ -> m
  }
}

fn coach_exited(m: Model, id: Int, code: Int, stderr: String) -> Model {
  case m.coach.process {
    coach.Running(current) if current == id -> {
      let reason = case stderr {
        "" -> "the coach exited with " <> int.to_string(code)
        text -> string.slice(text, 0, 160)
      }
      Model(..m, coach: coach.failed(m.coach, reason, sys.now_ms()))
    }
    _ -> m
  }
}

/// A run came back: the record keeps it, and the coach is told (unless
/// muted).
fn coach_ran(m: Model, run_id: Int, state: web.RunState) -> Model {
  case coach.is_off(m.coach), watched(m) {
    False, Some(s) -> {
      let now = sys.now_ms()
      let c = on_drill_coach(m.coach, s, now)
      coach.log_run(c, state)
      let c = coach.Coach(..c, run_news: coach.run_text(state))
      let c = coach.saw(c, current_code(s), now)
      // The run that taking a follow-up starts gets no turn of its own:
      // the follow-up's turn is the one (its news goes with the next).
      let c = case s.concept {
        Some(Session(auto_run: Some(started), ..)) if started == run_id -> c
        _ -> coach.ran(c, web.run_passed(state))
      }
      coach_step(Model(..m, coach: c), s, now)
    }
    _, _ -> m
  }
}

fn stop_process(c: coach.Coach) -> Nil {
  case c.process {
    coach.Running(id) -> coach.stop(id)
    _ -> Nil
  }
}

/// Stops the coach's process and removes its folder: on quitting.
fn stop_coach(m: Model) -> Model {
  stop_process(m.coach)
  case m.coach.cwd {
    "" -> Nil
    cwd -> sys.remove_dir(cwd)
  }
  Model(..m, coach: coach.blank(coach.Off))
}

/// The key that does a coach action in the drill as it is now.
pub fn coach_key(m: Model, action: Action) -> String {
  case context(m) {
    keymap.DrillCode(..) as ctx | keymap.DrillStep(..) as ctx ->
      keymap.key_for(ctx, m.prefix_key, action)
    _ ->
      keys.tmux_name(m.prefix_key)
      <> " "
      <> keymap.key_for(keymap.Prefixed, m.prefix_key, action)
  }
}

// --- concept sessions -------------------------------------------------------------
//
// A concept session is a sitting whose drills are three or four steps of one
// concept, picked from the record (`concept.pick`), with no grade per step.
// Each step is a question: `n` ends it and it is rated 0-10 (unless it never
// ran), every event goes to the coach daemon, and when the session ends the
// concept's card is reviewed once, by the questions' mean evidence.

/// A drill just opened in the sitting: a concept's step starts from its
/// starter, and the check for understanding comes first where it is wanted.
fn opened(m: Model, s: Sitting) -> Sitting {
  let s = case s.concept {
    Some(_) -> Sitting(..s, draft: starter(s.problem))
    None -> s
  }
  // Talking starts over on each drill, as the coach does.
  let s = Sitting(..s, talk: new_chat(Talking), talking: None)
  case chat_wanted(m, s) {
    True -> Sitting(..s, chat: Some(new_chat(BeforeCode)))
    False -> Sitting(..s, chat: None)
  }
}

/// The chat before the code: only with the coach on and watching the
/// drill, in a concept session or (if turned on) any drill.
pub fn chat_wanted(m: Model, s: Sitting) -> Bool {
  let settings = m.guest.concepts.settings
  coached(m, s)
  && case s.concept {
    Some(_) -> settings.chat_concepts
    None -> settings.chat_drills
  }
}

fn starter(p: Problem) -> String {
  option.map(p.check, fn(c) { c.starter }) |> option.unwrap("")
}

/// A key typed into a chat's line: either chat's.
fn chat_key(chat: Chat, raw: String) -> Chat {
  let state = chat.input
  let state = case raw, keys.printable(raw) {
    "backspace", _ -> input.backspace(state)
    "left", _ -> input.move_cursor_left(state)
    "right", _ -> input.move_cursor_right(state)
    "home", _ -> input.move_to_start(state)
    "end", _ | "ctrl+e", _ -> input.move_to_end(state)
    "ctrl+k", _ -> input.delete_to_end(state)
    "ctrl+u", _ -> input.clear_state(state)
    _, Ok(char) -> input.insert_char(widget_of(chat), state, char)
    _, Error(Nil) -> state
  }
  Chat(..chat, input: state)
}

/// Pasted text, as one line, into a chat's line.
fn chat_paste(chat: Chat, line: String) -> Chat {
  Chat(..chat, input: input.insert_char(widget_of(chat), chat.input, line))
}

/// A session of `c`: the steps the record says are weakest, in the
/// concept's order. The daemon is started for it if it isn't running, and
/// told the session has started, with how well the card is remembered now.
pub fn start_concept(m: Model, c: catalogue.Concept) -> Model {
  let lines = concept.read_record(c.id)
  start_steps(m, c, concept.pick(c.steps, concept.history(lines)))
}

/// A session of concept `c` on these steps (the tests pick them).
pub fn start_steps(
  m: Model,
  c: catalogue.Concept,
  steps: List(String),
) -> Model {
  let lines = concept.read_record(c.id)
  let steps =
    list.filter(steps, fn(stem) { result.is_ok(concept_track.ref_for(stem)) })
  case list.filter_map(steps, concept_track.ref_for) {
    [] -> say(m, "no steps to play for " <> c.title)
    refs -> {
      let at = sys.now_ms()
      let m = wake_coachd(m, at)
      let m =
        begin(
          m,
          refs,
          False,
          Some(Session(
            id: c.id,
            title: c.title,
            summary: c.summary,
            record: concept.summarize(lines),
            memory: coach.read_memory(c.id),
            started: at,
            steps:,
            played: [],
            runs: 0,
            passed: False,
            runs_to_pass: None,
            asked: 0,
            asked_hints: 0,
            auto_hints: 0,
            question_at: at,
            help: None,
            nudge: 0,
            announced: False,
            awaiting: case m.coachd.process {
              coachd.Starting(_, _) | coachd.Ready(_) -> Some(at)
              _ -> None
            },
            seq: 0,
            asking: False,
            pick: pick_start,
            rated: None,
            leaving: False,
            finished: [],
            ending: None,
            ended: None,
            offer: NoOffer,
            outcomes: [],
            taken: [],
            offers: 0,
            session_offers: 0,
            auto_run: None,
          )),
        )
      emit_with(m, "session_started", [], [#("r", recall_now(m, c.id))])
      |> settle(at)
    }
  }
}

/// The concept card's retrievability now, for the daemon's forgetting: 1.0
/// for a concept with no card (or no memory) yet.
pub fn recall_now(m: Model, id: String) -> Float {
  let store = m.guest.concepts
  case concept.card_for(store, id) {
    Some(concept.Card(card: fsrs.Card(memory: Some(_), ..) as card, ..)) ->
      fsrs.retrievability(card, now(), concept.scheduler(store.settings))
    _ -> 1.0
  }
}

/// The concepts of the list's group, easiest first.
pub fn group_concepts(m: Model) -> List(catalogue.Concept) {
  concept.in_group(m.concept_group)
}

/// The concepts of the list's group (`s` switches; `C-a s` is "choose a
/// track", so not that), each with its card, if it has one.
pub fn concept_rows(
  m: Model,
) -> List(#(catalogue.Concept, Option(concept.Card))) {
  list.map(group_concepts(m), fn(c) {
    #(c, concept.card_for(m.guest.concepts, c.id))
  })
}

/// The daemon's state of a concept, if it has told one.
pub fn concept_state(m: Model, id: String) -> Option(coachd.State) {
  coachd.state_of(m.coachd, id)
}

/// The concept's progress as the daemon last told it, oldest first: a
/// point per rated question. Empty while it hasn't said, or is off.
pub fn concept_history(m: Model, id: String) -> List(coachd.Point) {
  coachd.history_of(m.coachd, id) |> option.unwrap([])
}

/// A concept step's title, by its stem; the stem when it isn't known.
pub fn step_title(stem: String) -> String {
  case concept_track.ref_for(stem) {
    Ok(ref) -> ref.title
    Error(Nil) -> stem
  }
}

/// The concept session being played, if one is.
pub fn session_of(m: Model) -> Option(Session) {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..)) -> Some(session)
    _ -> None
  }
}

/// The help level the coach is at for this question: the daemon's, with
/// `+`/`-`. None while the daemon hasn't said it.
pub fn help_level(session: Session) -> Option(Int) {
  option.map(session.help, fn(help) {
    int.clamp(help + session.nudge, min: 0, max: 10)
  })
}

/// The coach at the help level of the question on screen, nudges and all;
/// None (as it always was) outside a concept session.
fn with_help(c: coach.Coach, s: Sitting) -> coach.Coach {
  coach.Coach(..c, help: case s.concept, s.learning {
    Some(session), _ -> Some(effective_help(session))
    None, Some(learning) -> Some(option.unwrap(learning.help, 10))
    None, None -> None
  })
}

/// The help level the coach works at on this question: the daemon's (10
/// while it hasn't said, or is off), with `+`/`-`.
pub fn effective_help(session: Session) -> Int {
  int.clamp(option.unwrap(session.help, 10) + session.nudge, min: 0, max: 10)
}

fn with_session(m: Model, change: fn(Session) -> Session) -> Model {
  with_sitting(m, fn(s) { Sitting(..s, concept: option.map(s.concept, change)) })
}

/// The step being played's stem.
fn stem_of(s: Sitting, session: Session) -> String {
  list.drop(session.steps, s.index) |> list.first |> result.unwrap("")
}

/// An event of the concept session for the daemon (or `pending.jsonl`):
/// its id, concept, session and time, then its own fields.
fn emit(m: Model, kind: String, fields: List(#(String, json.Json))) -> Model {
  emit_with(m, kind, fields, [])
}

/// An event with float fields, which are written apart (see `coachd.event`).
fn emit_with(
  m: Model,
  kind: String,
  fields: List(#(String, json.Json)),
  floats: List(#(String, Float)),
) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..)) -> {
      let at = sys.now_ms()
      let n = session.seq + 1
      let key = int.to_string(session.started)
      let event =
        coachd.event(
          id: key <> "-" <> int.to_string(n),
          concept: session.id,
          session: key,
          at:,
          kind:,
          fields:,
          floats:,
        )
      Model(..m, coachd: coachd.emit(m.coachd, event, at))
      |> with_session(fn(session) { Session(..session, seq: n) })
    }
    _ -> m
  }
}

/// A run of a concept's step came back: it counts, the run that first
/// passes is kept, and the daemon hears it. Runs after the question ended
/// don't count.
fn step_ran(m: Model, state: web.RunState) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), done: False, ..) as s)
      if !session.asking
    -> {
      let passed = web.run_passed(state)
      let runs = session.runs + 1
      let m =
        with_session(m, fn(session) {
          Session(
            ..session,
            runs:,
            passed: session.passed || passed,
            runs_to_pass: case session.runs_to_pass, passed {
              None, True -> Some(runs)
              other, _ -> other
            },
          )
        })
      let following = case session.offer {
        Taken(id:, ..) -> Some(id)
        _ -> None
      }
      let m =
        emit(m, "ran", [
          #("stem", json.string(stem_of(s, session))),
          #("passed", json.bool(passed)),
          #("failing", json.int(failing(state))),
          #("failing_cases", json.array(failing_cases(state), json.string)),
          #("followup", json.nullable(following, json.string)),
        ])
      case session.offer, session.runs_to_pass, passed {
        // The base passed for the first time: are follow-ups already met?
        NoOffer, None, True -> probe(m, follow_up_ids(m))
        Taken(id:, ask:, runs:), _, False ->
          with_session(m, fn(session) {
            Session(..session, offer: Taken(id:, ask:, runs: runs + 1))
          })
        Taken(id:, ..), _, True ->
          outcome(m, id, "passed")
          |> with_session(fn(session) { Session(..session, offer: NoOffer) })
          |> probe(follow_up_ids(m))
        _, _, _ -> m
      }
    }
    _ -> m
  }
}

/// How many cases a run failed: a run that errored or timed out fails one
/// at least (how many isn't known).
pub fn failing(state: web.RunState) -> Int {
  case state {
    web.Ran(web.Cases(results), _) -> list.count(results, fn(c) { !c.passed })
    web.Ran(_, _) -> 1
    _ -> 0
  }
}

/// The labels of the cases a run failed, at most 20, each cut to 120
/// characters (none when it errored or timed out: no case ran).
pub fn failing_cases(state: web.RunState) -> List(String) {
  case state {
    web.Ran(web.Cases(results), _) ->
      list.filter(results, fn(c) { !c.passed })
      |> list.take(20)
      |> list.map(fn(c) { string.slice(c.label, 0, 120) })
    _ -> []
  }
}

// --- follow-ups -------------------------------------------------------------------
//
// Once a question's base passes (plan §4), each eligible follow-up's harness
// runs on the draft, silently, one at a time: one that passes is met
// already. Then, if the gates allow, one is offered (picked by the daemon,
// or the first eligible), and taking it swaps the drill's harness for the
// follow-up's, the title and the draft kept, so the coach goes on.

/// The step's follow-ups, in file order.
fn follow_ups(m: Model) -> List(followups.FollowUp) {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..) as s) ->
      followups.for_stem(stem_of(s, session))
    _ -> []
  }
}

fn follow_up_ids(m: Model) -> List(String) {
  list.map(follow_ups(m), fn(f) { f.id })
}

fn follow_up(m: Model, id: String) -> Result(followups.FollowUp, Nil) {
  list.find(follow_ups(m), fn(f) { f.id == id })
}

/// Not offered or met yet on this question, and what it needs (if
/// anything) is met: passed, or met already.
pub fn eligible(
  f: followups.FollowUp,
  outcomes: List(#(String, String)),
) -> Bool {
  let needs_met = case f.needs {
    None -> True
    Some(need) ->
      case list.key_find(outcomes, need) {
        Ok("passed") | Ok("met_already") -> True
        _ -> False
      }
  }
  result.is_error(list.key_find(outcomes, f.id)) && needs_met
}

fn eligible_now(m: Model) -> List(followups.FollowUp) {
  case session_of(m) {
    Some(session) -> list.filter(follow_ups(m), eligible(_, session.outcomes))
    None -> []
  }
}

/// The kind of follow-up in a few words: "✓ already: faster".
pub fn kind_words(kind: followups.Kind) -> String {
  case kind {
    followups.Faster -> "faster"
    followups.Recursion -> "recursive"
    followups.TailRecursion -> "tail-recursive"
    followups.NoExtraSpace -> "no extra space"
    followups.NewRequirement -> "the new requirement"
  }
}

/// A follow-up of the step on screen, in a few words ("faster").
pub fn follow_up_words(m: Model, id: String) -> String {
  case follow_up(m, id) {
    Ok(f) -> kind_words(f.kind)
    Error(Nil) -> id
  }
}

/// The question's follow-ups as they went, oldest first, in words:
/// `#("faster", "passed")`.
pub fn follow_up_outcomes(m: Model) -> List(#(String, String)) {
  case session_of(m) {
    Some(session) ->
      list.reverse(session.outcomes)
      |> list.map(fn(pair) { #(follow_up_words(m, pair.0), pair.1) })
    None -> []
  }
}

/// `f follow-up` is shown: one is kept for asking.
pub fn follow_up_kept(m: Model) -> Bool {
  case session_of(m) {
    Some(Session(offer: Available, ..)) -> True
    _ -> False
  }
}

/// Runs the first eligible follow-up in `left` on the draft, silently (not
/// a run: no event, no coach); with none left, the offer is decided.
fn probe(m: Model, left: List(String)) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..) as s) -> {
      let all = follow_ups(m)
      let next =
        list.drop_while(left, fn(id) {
          case list.find(all, fn(f) { f.id == id }) {
            Ok(f) -> !eligible(f, session.outcomes)
            Error(Nil) -> True
          }
        })
      case next, list.find(all, fn(f) { Ok(f.id) == list.first(next) }) {
        [id, ..rest], Ok(f) -> {
          let question = session.question_at
          let _ =
            run.run(s.problem.language, token(m), s.draft, f.harness)
            |> promise.map(fn(state) {
              runtime.send(FollowUpProbed(question, id, state))
            })
          with_session(m, fn(session) {
            Session(..session, offer: Probing(id, rest))
          })
        }
        _, _ -> decide_offer(m)
      }
    }
    _ -> m
  }
}

/// A silent run came back: a pass is met already (logged, and shown in
/// the output), then on to the next.
fn probed(m: Model, question: Int, id: String, state: web.RunState) -> Model {
  case session_of(m) {
    Some(Session(
      offer: Probing(id: out, left:),
      question_at:,
      asking: False,
      ..,
    ))
      if out == id && question_at == question
    ->
      case web.run_passed(state) {
        True -> outcome(m, id, "met_already") |> probe(left)
        False -> probe(m, left)
      }
    _ -> m
  }
}

/// How a follow-up went: told to the daemon, kept for the rating screen.
fn outcome(m: Model, id: String, outcome: String) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..) as s) ->
      emit(m, "followup_outcome", [
        #("stem", json.string(stem_of(s, session))),
        #("followup", json.string(id)),
        #("outcome", json.string(outcome)),
      ])
      |> with_session(fn(session) {
        Session(..session, outcomes: [#(id, outcome), ..session.outcomes])
      })
    _ -> m
  }
}

fn set_offer(m: Model, offer: Offer) -> Model {
  with_session(m, fn(session) { Session(..session, offer:) })
}

/// The daemon's score for the concept: 0 with it off or not heard.
pub fn concept_score(m: Model, session: Session) -> Float {
  case coachd.is_ready(m.coachd), coachd.state_of(m.coachd, session.id) {
    True, Some(state) -> state.score
    _, _ -> 0.0
  }
}

/// What the gates (plan §4) allow now.
pub type Gate {
  /// No follow-up: it took 5 runs or more to pass, or 2 asked hints, or
  /// enough were offered (1 a question below a score of .6, else 2; 2 a
  /// session).
  Shut
  /// Below a score of .4: only `f follow-up`.
  OnAsking
  /// Offered at once.
  Open
}

pub fn gate(
  runs_to_pass runs_to_pass: Int,
  asked_hints asked_hints: Int,
  offers offers: Int,
  session_offers session_offers: Int,
  score score: Float,
) -> Gate {
  let per_question = case score <. 0.6 {
    True -> 1
    False -> 2
  }
  case
    runs_to_pass >= 5
    || asked_hints >= 2
    || offers >= per_question
    || session_offers >= 2,
    score <. 0.4
  {
    True, _ -> Shut
    False, True -> OnAsking
    False, False -> Open
  }
}

/// The probes are done: an eligible follow-up is offered, kept for `f`, or
/// none, as the gates say.
fn decide_offer(m: Model) -> Model {
  case session_of(m), eligible_now(m) {
    Some(_), [] -> set_offer(m, Closed)
    Some(session), _ ->
      case
        gate(
          runs_to_pass: option.unwrap(session.runs_to_pass, 0),
          asked_hints: session.asked_hints,
          offers: session.offers,
          session_offers: session.session_offers,
          score: concept_score(m, session),
        )
      {
        Shut -> set_offer(m, Closed)
        OnAsking -> set_offer(m, Available)
        Open -> choose_follow_up(m)
      }
    None, _ -> m
  }
}

/// The daemon is asked which follow-up to offer (it may ask its judge);
/// with it off, the first eligible, as written.
fn choose_follow_up(m: Model) -> Model {
  case m.sitting, eligible_now(m) {
    Some(Sitting(concept: Some(session), ..) as s), [first, ..] as all -> {
      let line = fn(req) {
        coachd.offer_line(
          req:,
          concept: session.id,
          stem: stem_of(s, session),
          eligible: list.map(all, fn(f) {
            coachd.Eligible(f.id, followups.kind_name(f.kind), f.ask)
          }),
          code: s.draft,
          variants: list.map(s.problem.solutions, fn(v) {
            #(v.label, v.complexity)
          }),
          help: effective_help(session),
          score: concept_score(m, session),
        )
      }
      case coachd.offer(m.coachd, line) {
        Ok(#(d, req)) ->
          Model(..m, coachd: d) |> set_offer(Choosing(req, sys.now_ms()))
        Error(Nil) -> offered(m, first.id, first.ask)
      }
    }
    _, _ -> set_offer(m, Closed)
  }
}

/// The first eligible follow-up, as written: when the daemon is off, gone,
/// slow or picks one that isn't eligible.
fn default_offer(m: Model) -> Model {
  case eligible_now(m) {
    [first, ..] -> offered(m, first.id, first.ask)
    [] -> set_offer(m, Closed)
  }
}

fn offered(m: Model, id: String, ask: String) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..) as s) ->
      emit(m, "followup_offered", [
        #("stem", json.string(stem_of(s, session))),
        #("followup", json.string(id)),
      ])
      |> with_session(fn(session) {
        Session(
          ..session,
          offer: Offered(id, ask),
          offers: session.offers + 1,
          session_offers: session.session_offers + 1,
        )
      })
    _ -> m
  }
}

/// The daemon's `followup` line: its pick offered with its ask (else the
/// authored one); a null pick is none this time, said nothing of.
fn picked(m: Model, req: String, pick: Option(String), ask: Option(String)) {
  case session_of(m) {
    Some(Session(offer: Choosing(req: wanted, ..), ..)) if wanted == req ->
      case pick {
        None -> set_offer(m, Closed)
        Some(id) ->
          case list.find(eligible_now(m), fn(f) { f.id == id }) {
            Ok(f) ->
              offered(m, id, case ask {
                Some(ask) if ask != "" -> ask
                _ -> f.ask
              })
            Error(Nil) -> default_offer(m)
          }
      }
    _ -> m
  }
}

/// How long "thinking…" may last before the first eligible is offered:
/// the daemon's judge has 15 s, and falls back itself.
const choose_wait_ms = 16_000

fn choosing_tick(m: Model, at: Int) -> Model {
  case session_of(m) {
    Some(Session(offer: Choosing(since:, ..), ..)) ->
      case at - since > choose_wait_ms || !coachd.is_ready(m.coachd) {
        True -> default_offer(m)
        False -> m
      }
    _ -> m
  }
}

/// `f`: the follow-up kept for asking.
fn ask_follow_up(m: Model) -> Model {
  case session_of(m) {
    Some(Session(offer: Available, ..)) -> choose_follow_up(m)
    _ -> say(m, "no follow-up now: one may come once the code passes")
  }
}

/// `↵` on an offer: the prompt grows, the harness is the follow-up's (the
/// title and the draft stay, so the coach goes on), the coach is told, and
/// it runs at once to show the new cases failing.
fn take_follow_up(m: Model) -> Step {
  case m.sitting {
    Some(
      Sitting(
        concept: Some(Session(offer: Offered(id:, ask:), ..) as session),
        problem: p,
        ..,
      ) as s,
    ) ->
      case follow_up(m, id), p.check {
        Ok(f), Some(check) -> {
          let s =
            Sitting(
              ..s,
              revealed: False,
              problem: problem.Problem(
                ..p,
                check: Some(problem.Check(..check, harness: f.harness)),
              ),
              concept: Some(
                Session(
                  ..session,
                  offer: Taken(id, ask, 0),
                  taken: list.append(session.taken, [ask]),
                  auto_run: Some(s.run_id + 1),
                ),
              ),
            )
          let m =
            Model(
              ..m,
              sitting: Some(s),
              coach: coach.want(m.coach, coach.FollowUp(id, ask)),
            )
          start_run(m, s)
        }
        _, _ -> #(m, [])
      }
    _ -> #(m, [])
  }
}

/// `n` on an offer: declined, and the next eligible one offered if the
/// gates allow; else the question ends, as `n` does.
fn decline_follow_up(m: Model) -> Model {
  case session_of(m) {
    Some(Session(offer: Offered(id:, ..), ..)) -> {
      let m = outcome(m, id, "declined") |> set_offer(NoOffer) |> decide_offer
      case session_of(m) {
        Some(Session(offer: Offered(..), ..))
        | Some(Session(offer: Choosing(..), ..)) -> m
        _ -> end_question(m)
      }
    }
    _ -> m
  }
}

/// The question is ending: a follow-up taken and not passed failed if it
/// was run on, else it was declined; anything still to come is dropped.
fn close_follow_up(m: Model) -> Model {
  case session_of(m) {
    Some(Session(offer: Taken(id:, runs:, ..), ..)) ->
      outcome(m, id, case runs > 1 {
        True -> "failed"
        False -> "declined"
      })
      |> set_offer(Closed)
    Some(_) -> set_offer(m, Closed)
    None -> m
  }
}

/// The coach answered a turn on a concept's step, or on a track's drill
/// that counts towards a concept: a hint it was asked for (`c`), whatever
/// it said, or a hint or error it gave of its own.
fn hinted(m: Model, reason: coach.Reason, reply: coach.Reply) -> Model {
  let asked = case reason, reply.kind {
    coach.Asked, coach.Silent -> None
    coach.Asked, _ -> Some(True)
    // Talking to the coach mid-question is asking it for help.
    coach.Talk(_), _ -> Some(True)
    coach.Idle, coach.Hint
    | coach.Idle, coach.Mistake
    | coach.AfterRun, coach.Hint
    | coach.AfterRun, coach.Mistake
    -> Some(False)
    _, _ -> None
  }
  case m.sitting, asked {
    _, None -> m
    Some(Sitting(concept: Some(session), done: False, ..) as s), Some(asked)
      if !session.asking
    ->
      with_session(m, fn(session) {
        case asked {
          True -> Session(..session, asked_hints: session.asked_hints + 1)
          False -> Session(..session, auto_hints: session.auto_hints + 1)
        }
      })
      |> emit("hint", [
        #("stem", json.string(stem_of(s, session))),
        #("asked", json.bool(asked)),
      ])
    Some(Sitting(learning: Some(learning), done: False, ..)), Some(asked) ->
      with_learning(m, fn(learning) {
        case asked {
          True -> Learning(..learning, asked_hints: learning.asked_hints + 1)
          False -> Learning(..learning, auto_hints: learning.auto_hints + 1)
        }
      })
      |> learning_emit("hint", [
        #("stem", json.string(learning.stem)),
        #("asked", json.bool(asked)),
      ])
    _, _ -> m
  }
}

/// The strip shows the coach's reply on a concept's step (or a track's
/// drill that counts towards one): the daemon hears what it said
/// (`coach_said`, the text cut to 300 characters), and, when the coach has
/// now named the same issue twice or more in a row, that it had to repeat
/// itself (`coach_repeated`, v1.4), for the memory page's recurring
/// mistakes.
fn told(m: Model, reply: coach.Reply) -> Model {
  let said = [
    #("line", json.nullable(reply.line, json.int)),
    #("text", json.string(string.slice(reply.text, 0, 300))),
  ]
  let repeat = case coach.repeated(m.coach), reply.kind {
    times, coach.Hint | times, coach.Mistake if times >= 2 -> Some(times)
    _, _ -> None
  }
  let both = fn(
    m,
    send: fn(Model, String, List(#(String, json.Json))) -> Model,
    stem,
  ) {
    let m = send(m, "coach_said", [#("stem", json.string(stem)), ..said])
    case repeat {
      Some(times) ->
        send(m, "coach_repeated", [
          #("stem", json.string(stem)),
          #("times", json.int(times)),
          ..said
        ])
      None -> m
    }
  }
  case m.sitting, reply.kind {
    _, coach.Silent -> m
    Some(Sitting(concept: Some(session), done: False, ..) as s), _
      if !session.asking
    -> both(m, emit, stem_of(s, session))
    Some(Sitting(learning: Some(learning), done: False, ..)), _ ->
      both(m, learning_emit, learning.stem)
    _, _ -> m
  }
}

/// `+`/`-`: the help level for this question only, logged.
fn nudge_help(m: Model, delta: Int) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), done: False, ..) as s)
      if !session.asking
    -> {
      let base = option.unwrap(session.help, 10)
      let before = int.clamp(base + session.nudge, min: 0, max: 10)
      let after = int.clamp(base + session.nudge + delta, min: 0, max: 10)
      case after == before {
        True -> say(m, "help is at " <> int.to_string(before) <> " already")
        False ->
          emit(m, "help_nudged", [
            #("stem", json.string(stem_of(s, session))),
            #("delta", json.int(delta)),
          ])
          |> with_session(fn(session) {
            Session(..session, nudge: session.nudge + delta)
          })
          |> say("help " <> int.to_string(after) <> " for this question")
      }
    }
    _ -> say(m, "the help level is for a concept session's questions")
  }
}

/// `n` (or a skip) on a concept's step: the question is over. With no run
/// it was skipped, with no rating; otherwise the rating comes up.
fn end_question(m: Model) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), done: False, ..))
      if !session.asking && session.ending == None
    ->
      case session.runs {
        0 -> finish_question(m, None) |> after_question
        _ ->
          close_follow_up(m)
          |> with_sitting(fn(s) {
            Sitting(
              ..s,
              concept: option.map(s.concept, fn(session) {
                Session(..session, asking: True, pick: pick_start)
              }),
              chat: None,
              talking: None,
              editing: None,
            )
          })
      }
    _ -> m
  }
}

/// A rating, 0-10, for the question just ended. The daemon's state as it
/// stands is kept, so the change the rating makes can be said once the
/// daemon tells it (nothing waits for that).
fn rate_question(m: Model, rating: Int) -> Model {
  case session_of(m) {
    Some(Session(asking: True, ..) as session) -> {
      let rated =
        coachd.state_of(m.coachd, session.id)
        |> option.map(fn(state) {
          Rated(
            at: sys.now_ms(),
            score: state.score,
            help: state.help,
            questions: state.questions,
          )
        })
      with_session(m, fn(session) { Session(..session, rated:) })
      |> finish_question(Some(rating))
      |> after_question
    }
    _ -> m
  }
}

/// `←`/`→` on the rating screen: the picker one along, kept to 0-10.
fn move_pick(m: Model, delta: Int) -> Model {
  with_session(m, fn(session) {
    case session.asking {
      True ->
        Session(
          ..session,
          pick: int.clamp(session.pick + delta, min: 0, max: 10),
        )
      False -> session
    }
  })
}

/// `↵` on the rating screen: rated as the picker stands.
fn confirm_pick(m: Model) -> Model {
  case session_of(m) {
    Some(Session(asking: True, pick:, ..)) -> rate_question(m, pick)
    _ -> m
  }
}

/// What a rating changed, once the daemon says: "score 42% → 51% · help 6 →
/// 5" (a value that didn't move is said once). Error while its state
/// hasn't counted the rating yet.
pub fn rating_change(rated: Rated, state: coachd.State) -> Result(String, Nil) {
  case state.questions > rated.questions {
    False -> Error(Nil)
    True ->
      Ok(
        "score "
        <> coachd.percent(rated.score)
        <> case coachd.percent(state.score) == coachd.percent(rated.score) {
          True -> ""
          False -> " → " <> coachd.percent(state.score)
        }
        <> " · help "
        <> int.to_string(rated.help)
        <> case state.help == rated.help {
          True -> ""
          False -> " → " <> int.to_string(state.help)
        },
      )
  }
}

/// `esc` on the rating screen: the question is logged unrated (it ran, so
/// it isn't skipped).
fn skip_rating(m: Model) -> Model {
  case session_of(m) {
    Some(Session(asking: True, ..)) ->
      finish_question(m, None) |> after_question
    _ -> m
  }
}

/// `esc` then `↵` on a concept step: the session ends as it would after
/// its last step (the card reviewed from the rated questions, once the
/// daemon has said their evidence, and the summary up). With no question
/// rated it only leaves: the session waits on the drill window. A question
/// still open isn't rated.
fn end_session(m: Model) -> Model {
  let m = with_session(m, fn(session) { Session(..session, leaving: False) })
  case session_of(m) {
    Some(session) ->
      case list.any(session.finished, fn(f) { f.rating != None }) {
        False ->
          Model(..m, screen: screen.Study, last_screen: Some(m.screen))
          |> say(
            "nothing rated yet: the session waits ("
            <> window_keys(m, screen.Drill)
            <> " goes back)",
          )
        True -> {
          let at = sys.now_ms()
          with_sitting(m, fn(s) {
            Sitting(
              ..s,
              done: True,
              chat: None,
              talking: None,
              editing: None,
              concept: Some(Session(..session, ending: Some(at))),
            )
          })
          |> settle(at)
        }
      }
    None -> m
  }
}

/// The question is over: the daemon hears how it went, the record keeps
/// it, and its draft goes (the next session starts it fresh).
fn finish_question(m: Model, rating: Option(Int)) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..) as s) -> {
      let step = stem_of(s, session)
      let seconds = int.max(0, sys.now_ms() - session.question_at) / 1000
      let m =
        emit(m, "question_finished", [
          #("stem", json.string(step)),
          #("rating", json.nullable(rating, json.int)),
          #("runs_to_pass", json.nullable(session.runs_to_pass, json.int)),
          #("runs_total", json.int(session.runs)),
          #("asked_hints", json.int(session.asked_hints)),
          #("auto_hints", json.int(session.auto_hints)),
          #("seconds", json.int(seconds)),
          #("skipped", json.bool(session.runs == 0)),
        ])
      let on_this =
        m.coach.drill
        == Some(coach.drill_id(s.problem.title, s.problem.language))
      let hints = case on_this {
        True ->
          list.count(m.coach.said, fn(said) {
            said.reply.kind == coach.Hint || said.reply.kind == coach.Mistake
          })
        False -> 0
      }
      let result =
        StepResult(
          step:,
          title: s.problem.title,
          passed: session.passed,
          runs: session.runs,
          hints:,
          peeked: s.peeked,
          asked: session.asked,
          rating:,
        )
      concept.log(session.id, "step", [
        #("session", json.int(session.started)),
        #("step", json.string(step)),
        #("title", json.string(s.problem.title)),
        #("passed", json.bool(result.passed)),
        #("runs", json.int(result.runs)),
        #("hints", json.int(hints)),
        #("peeked", json.bool(result.peeked)),
        #("questions", json.int(result.asked)),
        #("rating", json.nullable(rating, json.int)),
      ])
      drop_draft(m, s.ref)
      |> with_sitting(fn(s) {
        Sitting(..s, chat: None, talking: None, editing: None)
      })
      |> with_session(fn(session) {
        Session(
          ..session,
          played: [result, ..session.played],
          finished: [Finished(step, rating, None), ..session.finished],
          runs: 0,
          passed: False,
          runs_to_pass: None,
          asked: 0,
          asked_hints: 0,
          auto_hints: 0,
          help: None,
          nudge: 0,
          announced: False,
          asking: False,
          offer: NoOffer,
          outcomes: [],
          taken: [],
          offers: 0,
          awaiting: case m.coachd.process {
            coachd.Starting(_, _) | coachd.Ready(_) -> Some(sys.now_ms())
            _ -> None
          },
        )
      })
    }
    _ -> m
  }
}

/// After a question: the next step, or the end of the session.
fn after_question(m: Model) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(session), ..) as s) ->
      case s.index + 1 < list.length(s.refs) {
        True -> {
          let at = sys.now_ms()
          advance_at(m, None, at)
          |> with_session(fn(session) {
            Session(
              ..session,
              question_at: at,
              memory: coach.read_memory(session.id),
            )
          })
          |> settle(at)
        }
        False ->
          case list.any(session.finished, fn(f) { f.rating != None }) {
            // Nothing rated: nothing to review the card by.
            False ->
              with_sitting(m, fn(s) { Sitting(..s, done: True) })
              |> say("nothing was rated: the concept's card is as it was")
            True -> {
              let at = sys.now_ms()
              with_sitting(m, fn(s) {
                Sitting(
                  ..s,
                  done: True,
                  concept: Some(Session(..session, ending: Some(at))),
                )
              })
              |> settle(at)
            }
          }
      }
    _ -> m
  }
}

/// How long to wait for the daemon's state after `session_started` before
/// announcing a question with the level last heard.
const announce_wait_ms = 1500

/// How long to wait at the end for the daemon's evidence of the last
/// questions before grading the card by the ratings.
const evidence_wait_ms = 2000

/// What waits on the daemon, done once it can be: the question announced
/// (`question_started`, with the help level), and the card reviewed at the
/// end.
fn settle(m: Model, at: Int) -> Model {
  settle_session(m, at) |> settle_learning(at)
}

fn settle_session(m: Model, at: Int) -> Model {
  let live = case m.coachd.process {
    coachd.Starting(_, _) | coachd.Ready(_) -> True
    _ -> False
  }
  case m.sitting {
    Some(Sitting(concept: Some(session), done: False, ..) as s)
      if !session.announced && !session.asking
    -> {
      let waiting = case session.awaiting, m.coachd.process {
        Some(_), coachd.Starting(_, _) -> True
        Some(since), coachd.Ready(_) -> at - since < announce_wait_ms
        _, _ -> False
      }
      case waiting {
        True -> m
        False -> {
          let help =
            coachd.state_of(m.coachd, session.id)
            |> option.map(fn(state) { state.help })
          emit(m, "question_started", [
            #("stem", json.string(stem_of(s, session))),
            #("help", json.int(option.unwrap(help, 10))),
          ])
          |> with_session(fn(session) {
            Session(..session, help:, announced: True, awaiting: None)
          })
        }
      }
    }
    Some(Sitting(concept: Some(Session(ending: Some(since), ..) as session), ..)) -> {
      let heard =
        list.all(session.finished, fn(f) { f.rating == None || f.e != None })
      case heard || !live || at - since >= evidence_wait_ms {
        True -> review_concept(m)
        False -> m
      }
    }
    _ -> m
  }
}

/// The session is over (its steps done, or left before): the concept's
/// card is reviewed by the mean evidence of its rated questions (the
/// daemon's, or rating / 10 where it hasn't said), the daemon hears it, and
/// the record keeps it. Nothing when no question was rated.
fn review_concept(m: Model) -> Model {
  case m.sitting {
    Some(Sitting(concept: Some(Session(ended: None, ..) as session), ..)) -> {
      let rated =
        list.filter_map(session.finished, fn(f) {
          case f.rating {
            Some(rating) -> Ok(#(rating, f.e))
            None -> Error(Nil)
          }
        })
      case rated {
        [] -> m
        _ -> {
          let values =
            list.map(rated, fn(r) {
              option.unwrap(r.1, int.to_float(r.0) /. 10.0)
            })
          let mean =
            list.fold(values, 0.0, float.add)
            /. int.to_float(list.length(values))
          let evidence = list.all(rated, fn(r) { r.1 != None })
          let rating = grade_of_mean(mean)
          let moment = now()
          let #(concepts, card) =
            concept.review(m.guest.concepts, session.id, rating, moment)
          let seconds = fsrs.interval_seconds(card.card, moment)
          let due_at = float.round(fsrs.to_epoch(card.card.due) *. 1000.0)
          let m =
            emit(m, "session_ended", [
              #("fsrs_rating", json.int(fsrs.rating_to_int(rating))),
              #("due_at", json.int(due_at)),
            ])
          // The concepts screen's sparkline takes in this session's points.
          let m = Model(..m, coachd: coachd.ask_history(m.coachd, session.id))
          let played = list.reverse(session.played)
          concept.log(session.id, "session", [
            #("session", json.int(session.started)),
            #("steps", json.array(played, fn(r) { json.string(r.step) })),
            #("passes", json.int(list.count(played, fn(r) { r.passed }))),
            #("hints", json.int(list.fold(played, 0, fn(n, r) { n + r.hints }))),
            #(
              "questions",
              json.int(list.fold(played, 0, fn(n, r) { n + r.asked })),
            ),
            #("rating", json.string(concept.rating_name(rating))),
            #("mean", json.float(mean)),
            #("evidence", json.bool(evidence)),
            #("due_s", json.int(seconds)),
          ])
          let score =
            coachd.state_of(m.coachd, session.id)
            |> option.map(fn(state) {
              #(state.session_score_start, state.score, state.help)
            })
          Model(..m, guest: store.Guest(..m.guest, concepts:))
          |> save_guest
          |> with_session(fn(session) {
            Session(
              ..session,
              ending: None,
              ended: Some(Ended(rating:, seconds:, mean:, evidence:, score:)),
            )
          })
        }
      }
    }
    _ -> m
  }
}

/// The card's rating for a session's mean evidence: below .4 again, below
/// .6 hard, below .85 good, else easy.
pub fn grade_of_mean(mean: Float) -> fsrs.Rating {
  case mean {
    _ if mean <. 0.4 -> fsrs.Again
    _ if mean <. 0.6 -> fsrs.Hard
    _ if mean <. 0.85 -> fsrs.Good
    _ -> fsrs.Easy
  }
}

/// A concept session is being left (quit, a new sitting, the window
/// closed): if a question was rated, the card is reviewed now, with what
/// the daemon has said. A question still open is left unfinished.
fn close_session(m: Model) -> Model {
  case session_of(m) {
    Some(Session(ended: None, ..)) -> review_concept(m)
    _ -> leave_learning(m)
  }
}

// --- track drills that count towards a concept -----------------------------------
//
// A track's drill whose concept `concept.of_drill` finds (the concept that
// lists its stem, or covers its group) is told to the coach daemon as a
// session of that concept with one question: `session_started` and
// `question_started` as it opens, its runs, hints and the coach's words as
// it goes, and the drill's 0-10 rating as the question's rating. The coach
// on it works at the concept's help level, with its memory page, as on a
// concept's step; the concept's card is reviewed by the rating, so the
// concepts list moves. Left unrated (a skip, a new sitting, quitting), the
// question finishes with no rating and the card stays as it was. A drill of
// no concept is as it always was.

/// The drill just opened in the sitting counts towards a concept: the
/// daemon is started if it isn't running, and told the session started.
fn start_learning(m: Model) -> Model {
  case m.sitting {
    Some(
      Sitting(concept: None, learning: None, done: False, waiting: False, ..) as s,
    ) ->
      case s.problem.check, concept.of_drill(s.ref) {
        Some(_), Some(c) -> {
          let at = sys.now_ms()
          let m = wake_coachd(m, at)
          let learning =
            Learning(
              id: c.id,
              title: c.title,
              summary: c.summary,
              record: concept.summarize(concept.read_record(c.id)),
              memory: coach.read_memory(c.id),
              stem: concept.stem_of_drill(s.ref),
              started: at,
              seq: 0,
              help: None,
              announced: False,
              awaiting: case m.coachd.process {
                coachd.Starting(_, _) | coachd.Ready(_) -> Some(at)
                _ -> None
              },
              runs: 0,
              passed: False,
              runs_to_pass: None,
              asked_hints: 0,
              auto_hints: 0,
            )
          // Forgetting since the card's last review is the daemon's once
          // per concept while the app runs: a second drill of the concept
          // with no review between would count the same time again.
          let r = case list.contains(m.forgotten, c.id) {
            True -> 1.0
            False -> recall_now(m, c.id)
          }
          Model(..m, forgotten: [
            c.id,
            ..list.filter(m.forgotten, fn(id) { id != c.id })
          ])
          |> with_sitting(fn(s) { Sitting(..s, learning: Some(learning)) })
          |> learning_emit_with("session_started", [], [#("r", r)])
          |> settle(at)
        }
        _, _ -> m
      }
    _ -> m
  }
}

fn with_learning(m: Model, change: fn(Learning) -> Learning) -> Model {
  with_sitting(m, fn(s) {
    Sitting(..s, learning: option.map(s.learning, change))
  })
}

/// The drill's session in the daemon's events: `t<ms>`, apart from a
/// concept session's `<ms>`.
fn learning_key(learning: Learning) -> String {
  "t" <> int.to_string(learning.started)
}

/// The track drill being played that counts towards a concept, if one is.
pub fn learning_of(m: Model) -> Option(Learning) {
  case m.sitting {
    Some(Sitting(learning: Some(learning), ..)) -> Some(learning)
    _ -> None
  }
}

fn learning_emit(
  m: Model,
  kind: String,
  fields: List(#(String, json.Json)),
) -> Model {
  learning_emit_with(m, kind, fields, [])
}

/// An event of the drill's session for the daemon (or `pending.jsonl`), as
/// `emit_with` makes a concept session's.
fn learning_emit_with(
  m: Model,
  kind: String,
  fields: List(#(String, json.Json)),
  floats: List(#(String, Float)),
) -> Model {
  case learning_of(m) {
    Some(learning) -> {
      let at = sys.now_ms()
      let n = learning.seq + 1
      let key = learning_key(learning)
      let event =
        coachd.event(
          id: key <> "-" <> int.to_string(n),
          concept: learning.id,
          session: key,
          at:,
          kind:,
          fields:,
          floats:,
        )
      Model(..m, coachd: coachd.emit(m.coachd, event, at))
      |> with_learning(fn(learning) { Learning(..learning, seq: n) })
    }
    None -> m
  }
}

/// The question announced (`question_started`, with the help level) once
/// the daemon's state after `session_started` is in, or it can't come.
fn settle_learning(m: Model, at: Int) -> Model {
  case m.sitting {
    Some(Sitting(learning: Some(learning), done: False, ..))
      if !learning.announced
    -> {
      let waiting = case learning.awaiting, m.coachd.process {
        Some(_), coachd.Starting(_, _) -> True
        Some(since), coachd.Ready(_) -> at - since < announce_wait_ms
        _, _ -> False
      }
      case waiting {
        True -> m
        False -> announce_learning(m)
      }
    }
    _ -> m
  }
}

fn announce_learning(m: Model) -> Model {
  case learning_of(m) {
    Some(learning) if !learning.announced -> {
      let help =
        coachd.state_of(m.coachd, learning.id)
        |> option.map(fn(state) { state.help })
      learning_emit(m, "question_started", [
        #("stem", json.string(learning.stem)),
        #("help", json.int(option.unwrap(help, 10))),
      ])
      |> with_learning(fn(learning) {
        Learning(..learning, help:, announced: True, awaiting: None)
      })
    }
    _ -> m
  }
}

/// A run of the drill came back: it counts, as a concept step's does.
fn learning_ran(m: Model, state: web.RunState) -> Model {
  case m.sitting {
    Some(Sitting(learning: Some(learning), done: False, ..)) -> {
      let passed = web.run_passed(state)
      let runs = learning.runs + 1
      with_learning(m, fn(learning) {
        Learning(
          ..learning,
          runs:,
          passed: learning.passed || passed,
          runs_to_pass: case learning.runs_to_pass, passed {
            None, True -> Some(runs)
            other, _ -> other
          },
        )
      })
      |> learning_emit("ran", [
        #("stem", json.string(learning.stem)),
        #("passed", json.bool(passed)),
        #("failing", json.int(failing(state))),
        #("failing_cases", json.array(failing_cases(state), json.string)),
        #("followup", json.null()),
      ])
    }
    _ -> m
  }
}

/// The drill is over: the daemon hears its question finished, with the
/// drill's 0-10 rating when it was rated, and the concept's record keeps
/// it. Rated, the concept's card is reviewed by it and the session ends.
fn finish_learning(m: Model, rating: Option(Int)) -> Model {
  case m.sitting {
    Some(Sitting(learning: Some(learning), ..) as s) -> {
      let m = announce_learning(m)
      let peeked = s.peeked || s.revealed
      let seconds = int.max(0, sys.now_ms() - learning.started) / 1000
      let m =
        learning_emit(m, "question_finished", [
          #("stem", json.string(learning.stem)),
          #("rating", json.nullable(rating, json.int)),
          #("runs_to_pass", json.nullable(learning.runs_to_pass, json.int)),
          #("runs_total", json.int(learning.runs)),
          #("asked_hints", json.int(learning.asked_hints)),
          #("auto_hints", json.int(learning.auto_hints)),
          #("seconds", json.int(seconds)),
          #("skipped", json.bool(learning.runs == 0)),
          #("peeked", json.bool(peeked)),
        ])
      concept.log(learning.id, "step", [
        #("session", json.int(learning.started)),
        #("step", json.string(learning.stem)),
        #("title", json.string(s.problem.title)),
        #("track", json.string(s.ref.category)),
        #("passed", json.bool(learning.passed)),
        #("runs", json.int(learning.runs)),
        #("hints", json.int(learning.asked_hints + learning.auto_hints)),
        #("peeked", json.bool(peeked)),
        #("questions", json.int(0)),
        #("rating", json.nullable(rating, json.int)),
      ])
      let m = case rating {
        None -> m
        Some(score) -> review_learnt(m, learning, score)
      }
      with_sitting(m, fn(s) { Sitting(..s, learning: None) })
    }
    _ -> m
  }
}

/// A rated track drill reviews its concept's card, as a concept session
/// does by its mean (here, the one rating / 10), and ends its session.
fn review_learnt(m: Model, learning: Learning, score: Int) -> Model {
  let rating = grade_of_mean(int.to_float(int.clamp(score, 0, 10)) /. 10.0)
  let moment = now()
  let #(concepts, card) =
    concept.review(m.guest.concepts, learning.id, rating, moment)
  let seconds = fsrs.interval_seconds(card.card, moment)
  let due_at = float.round(fsrs.to_epoch(card.card.due) *. 1000.0)
  let m =
    learning_emit(m, "session_ended", [
      #("fsrs_rating", json.int(fsrs.rating_to_int(rating))),
      #("due_at", json.int(due_at)),
    ])
  concept.log(learning.id, "session", [
    #("session", json.int(learning.started)),
    #("steps", json.array([learning.stem], json.string)),
    #(
      "passes",
      json.int(case learning.passed {
        True -> 1
        False -> 0
      }),
    ),
    #("hints", json.int(learning.asked_hints + learning.auto_hints)),
    #("questions", json.int(0)),
    #("rating", json.string(concept.rating_name(rating))),
    #("mean", json.float(int.to_float(score) /. 10.0)),
    #("evidence", json.bool(False)),
    #("due_s", json.int(seconds)),
  ])
  Model(
    ..m,
    guest: store.Guest(..m.guest, concepts:),
    coachd: coachd.ask_history(m.coachd, learning.id),
    // Reviewed now: the next drill of the concept forgets nothing more.
    forgotten: [
      learning.id,
      ..list.filter(m.forgotten, fn(id) { id != learning.id })
    ],
  )
  |> save_guest
  |> say(
    learning.title
    <> " · rated "
    <> int.to_string(score)
    <> "/10 · due "
    <> concept.due_text(seconds),
  )
}

/// The drill is left unrated (a skip, a new sitting, quitting): its
/// question finishes with no rating.
fn leave_learning(m: Model) -> Model {
  finish_learning(m, None)
}

// --- the coach daemon -------------------------------------------------------------
//
// `coachd.gleam` decides; these apply its decisions to the model. Nothing
// waits on the daemon: its lines come back as `CoachdLine`.

/// Starts the daemon if it should be running: for a concept session, or the
/// concepts list.
fn wake_coachd(m: Model, at: Int) -> Model {
  let d = m.coachd
  case coachd.should_start(d, at) {
    False -> m
    True ->
      case
        coachd.start(
          d,
          "",
          fn(id, line) { runtime.send(CoachdLine(id, line)) },
          fn(id, code, stderr) { runtime.send(CoachdExited(id, code, stderr)) },
        )
      {
        Ok(id) ->
          Model(
            ..m,
            coachd: coachd.Daemon(..d, process: coachd.Starting(id, at)),
          )
        Error(reason) ->
          Model(
            ..m,
            coachd: coachd.Daemon(
              ..d,
              process: coachd.Failed(at, reason),
              failures: d.failures + 1,
            ),
          )
      }
  }
}

/// Asks the daemon for every concept's state, for the concepts list.
fn get_states(m: Model) -> Model {
  Model(
    ..m,
    coachd: list.fold(concept.all(), m.coachd, fn(d, c) { coachd.get(d, c.id) }),
  )
}

/// Asks the daemon for every concept's progress (v1.2), for the concepts
/// screen's sparklines: all of them, as every group may be on screen.
/// Nothing while it is off, starting or older; once it is ready, again.
fn get_histories(m: Model) -> Model {
  Model(
    ..m,
    coachd: list.fold(concept.all(), m.coachd, fn(d, c) {
      coachd.ask_history(d, c.id)
    }),
  )
}

fn coachd_said(m: Model, id: Int, said: coachd.Incoming) -> Model {
  let current = case m.coachd.process {
    coachd.Starting(current, _) | coachd.Ready(current) -> current == id
    _ -> False
  }
  let at = sys.now_ms()
  case current, said {
    False, _ -> m
    True, coachd.Said(_, capabilities) -> {
      let m =
        Model(..m, coachd: coachd.readied(m.coachd, id, capabilities))
        |> get_states
      let m = case m.concepts {
        Some(_) -> get_histories(m)
        None -> m
      }
      // The wait for the state after `session_started` starts now.
      with_session(m, fn(session) {
        case session.awaiting {
          Some(_) -> Session(..session, awaiting: Some(at))
          None -> session
        }
      })
      |> with_learning(fn(learning) {
        case learning.awaiting {
          Some(_) -> Learning(..learning, awaiting: Some(at))
          None -> learning
        }
      })
      |> settle(at)
    }
    True, coachd.HistoryOf(concept, _, points) ->
      Model(..m, coachd: coachd.heard_history(m.coachd, concept, points))
    True, coachd.StateOf(concept, _, state) -> {
      let m =
        Model(..m, coachd: coachd.heard(m.coachd, concept, state))
        |> said_rating(concept, state, at)
      case session_of(m) {
        Some(session) if session.id == concept -> {
          // The state is past this session's last event that moves the
          // help level: in the session, with its finished questions.
          let caught_up =
            state.in_session
            && result.is_ok(coachd.evidence(
              state,
              rated_stems(session.finished),
            ))
          with_session(m, fn(session) {
            Session(
              ..session,
              awaiting: case caught_up {
                True -> None
                False -> session.awaiting
              },
              finished: with_evidence(session.finished, state),
            )
          })
          |> settle(at)
        }
        _ ->
          case m.sitting {
            // The state after the drill's `session_started`: its help level.
            Some(Sitting(learning: Some(learning), ..))
              if learning.id == concept && state.in_session
            ->
              with_learning(m, fn(learning) {
                Learning(..learning, awaiting: None)
              })
              |> settle(at)
            _ -> m
          }
      }
    }
    True, coachd.Followup(req, pick, ask) -> picked(m, req, pick, ask)
    // The coach coachd runs (v1.3), as if it were a process here.
    True, coachd.CoachReply(req, text, is_error) ->
      case coach.remote_id(req) {
        Ok(coach_id) -> coach_replied(m, coach_id, text, is_error)
        Error(Nil) -> m
      }
    True, coachd.CoachStatus(req, status, message) ->
      case coach.remote_ended(req, status) {
        Ok(coach_id) -> coach_exited(m, coach_id, -1, message)
        Error(Nil) -> m
      }
    True, _ -> m
  }
}

/// The concept's state after a rating: what it changed is said, if it came
/// in time and the session goes on (its end says it anyway).
fn said_rating(
  m: Model,
  concept: String,
  state: coachd.State,
  at: Int,
) -> Model {
  case m.sitting {
    Some(
      Sitting(concept: Some(Session(rated: Some(rated), ..) as session), ..) as s,
    )
      if session.id == concept
    ->
      case rating_change(rated, state) {
        Error(Nil) -> m
        Ok(text) -> {
          let m =
            with_session(m, fn(session) { Session(..session, rated: None) })
          case at - rated.at <= rated_wait_ms && !s.done {
            True -> say(m, session.title <> " · " <> text)
            False -> m
          }
        }
      }
    _ -> m
  }
}

/// This session's rated questions' stems, newest first: what the daemon
/// keeps in `recent` (a question with no rating isn't there).
fn rated_stems(finished: List(Finished)) -> List(String) {
  list.filter_map(finished, fn(f) {
    case f.rating {
      Some(_) -> Ok(f.stem)
      None -> Error(Nil)
    }
  })
}

/// The daemon's evidence for this session's rated questions, where its
/// newest `recent` entries are them, in order.
fn with_evidence(
  finished: List(Finished),
  state: coachd.State,
) -> List(Finished) {
  case coachd.evidence(state, rated_stems(finished)) {
    Ok(recent) -> {
      let #(_, finished) =
        list.map_fold(finished, recent, fn(recent, f) {
          case f.rating, recent {
            Some(_), [r, ..rest] -> #(rest, case r.e {
              Some(_) -> Finished(..f, e: r.e)
              None -> f
            })
            _, _ -> #(recent, f)
          }
        })
      finished
    }
    Error(Nil) -> finished
  }
}

fn coachd_exited(m: Model, id: Int, code: Int, stderr: String) -> Model {
  let reason = case stderr {
    "" -> "coachd exited with " <> int.to_string(code)
    text -> string.slice(text, 0, 160)
  }
  let at = sys.now_ms()
  // Its coaches went with it.
  let m =
    list.fold(coach.remotes_gone(), m, fn(m, coach_id) {
      coach_exited(m, coach_id, -1, reason)
    })
  Model(..m, coachd: coachd.died(m.coachd, id, reason, at)) |> settle(at)
}

/// Every frame: a daemon that never said it was ready is given up on, one
/// that died is started again while a concept session goes on, and what
/// waits on it is done once its wait is over. True when that changed what
/// is shown.
fn coachd_tick(m: Model, at: Int) -> #(Model, Bool) {
  let m = case coachd.timed_out(m.coachd, at) {
    True -> Model(..m, coachd: coachd.gave_up(m.coachd))
    False -> m
  }
  let m = case m.coachd.process, session_of(m) {
    coachd.Failed(_, _), Some(Session(ended: None, ..)) if !m.quit ->
      wake_coachd(m, at)
    _, _ -> m
  }
  let before = #(session_of(m), coachd.is_off(m.coachd))
  let m = settle(m, at) |> choosing_tick(at)
  #(m, #(session_of(m), coachd.is_off(m.coachd)) != before)
}

/// A step's draft goes when the step is over, as a grade takes a drill's.
fn drop_draft(m: Model, ref: ProblemRef) -> Model {
  let m =
    Model(
      ..m,
      shared: web.Model(
        ..m.shared,
        drafts: guest.drop_draft(m.shared.drafts, ref),
      ),
    )
  case m.shared.mode {
    web.Guest -> {
      let local =
        guest.Local(
          ..m.guest.local,
          drafts: guest.drop_draft(m.guest.local.drafts, ref),
        )
      Model(..m, guest: store.Guest(..m.guest, local:)) |> save_guest
    }
    web.Account(_) -> m
  }
}

// --- the check for understanding ----------------------------------------------------

/// A question for the coach is out, or waiting to go.
pub fn chat_waiting(m: Model) -> Bool {
  case m.coach.in_flight, m.coach.pending {
    Some(coach.InFlight(reason: coach.Clarify(_), ..)), _ -> True
    _, Some(coach.Clarify(_)) -> True
    _, _ -> False
  }
}

/// ↵ in the chat: what was typed goes to the coach; an empty line ends the
/// chat and opens the code.
fn chat_submit(m: Model) -> Model {
  case m.sitting {
    Some(Sitting(chat: Some(chat), ..) as s) ->
      case string.trim(chat.input.value), chat_waiting(m) {
        "", _ -> end_chat(m, False)
        _, True -> say(m, "the coach is still answering")
        text, False -> {
          let now = sys.now_ms()
          let c = on_drill_coach(m.coach, s, now)
          // Asking is a reason to try a coach that gave up again.
          let c = case c.process {
            coach.Failed(_, reason) ->
              coach.Coach(..c, failures: 0, process: coach.Failed(0, reason))
            _ -> c
          }
          coach.log_here(c, "ask", [#("text", json.string(text))])
          let m =
            Model(..m, coach: coach.want(c, coach.Clarify(text)))
            |> with_sitting(fn(s) {
              Sitting(
                ..s,
                chat: Some(
                  Chat(
                    ..chat,
                    input: input.state_new(),
                    said: list.append(chat.said, [#(True, text)]),
                  ),
                ),
                concept: option.map(s.concept, fn(session) {
                  Session(..session, asked: session.asked + 1)
                }),
              )
            })
          coach_step(m, s, now)
        }
      }
    _ -> m
  }
}

/// The chat ends (or is skipped) and the code pane opens.
fn end_chat(m: Model, skipped: Bool) -> Model {
  case m.sitting {
    Some(Sitting(chat: Some(chat), ..) as s) -> {
      let c = on_drill_coach(m.coach, s, sys.now_ms())
      coach.log_here(c, "chat", [
        #("skipped", json.bool(skipped)),
        #("questions", json.int(list.count(chat.said, fn(said) { said.0 }))),
      ])
      Model(..m, coach: c)
      |> with_sitting(fn(s) {
        Sitting(..s, chat: None, pane: CodePane, last_pane: s.pane)
      })
    }
    _ -> m
  }
}

/// The coach's answer to a question in the chat: shown there and logged.
/// The chat may have ended while it was out: then it is only logged.
fn chat_answered(m: Model, text: String, is_error: Bool, took: Int) -> Model {
  let c = m.coach
  let answer = case is_error {
    True -> Error(Nil)
    False -> coach.parse_answer(text)
  }
  let #(c, line) = case answer {
    Ok(answer) -> {
      coach.log_here(c, "answer", [
        #("text", json.string(answer)),
        #("ms", json.int(took)),
      ])
      #(coach.Coach(..c, in_flight: None, failures: 0), answer)
    }
    Error(Nil) -> {
      coach.log_here(
        c,
        case is_error {
          True -> "failed"
          False -> "unreadable"
        },
        [#("text", json.string(string.slice(text, 0, 300)))],
      )
      #(coach.lost(c), "(no answer came: ask again, or start coding)")
    }
  }
  Model(..m, coach: c)
  |> with_sitting(fn(s) {
    case s.chat {
      Some(chat) ->
        Sitting(
          ..s,
          chat: Some(
            Chat(..chat, said: list.append(chat.said, [#(False, line)])),
          ),
        )
      None -> s
    }
  })
}

// --- talking to the coach -----------------------------------------------------------
//
// The talk box: a line to type to the coach any time on a drill it watches,
// `t` (or the prefix and `t` while an editor has the keys). Each line is a
// `Talk` turn; the answer goes to the box's transcript, even when it comes
// after the box is closed, and to the strip's history (`H`). The transcript
// is the drill's: reopening shows it, a new drill clears it.

/// A talk turn is out, or waiting to go.
pub fn talk_waiting(m: Model) -> Bool {
  case m.coach.in_flight, m.coach.pending {
    Some(coach.InFlight(reason: coach.Talk(_), ..)), _ -> True
    _, Some(coach.Talk(_)) -> True
    _, _ -> False
  }
}

/// `t`: the box opens over the output pane and the coach's strip, with what
/// was said on this drill. `esc` gives the focus back to the pane it was on.
fn open_talk(m: Model) -> Model {
  case coach.is_off(m.coach), watched(m) {
    True, _ ->
      say(m, "the coach is off (GLEAMDRILL_COACH=0, or no claude on the PATH)")
    False, None -> say(m, "the coach watches drills with code to run")
    False, Some(_) if m.screen != screen.Drill ->
      say(m, "the coach talks on the drill window")
    False, Some(Sitting(chat: Some(_), ..)) ->
      say(m, "the check before the code is up: ask the coach there")
    False, Some(Sitting(talking: Some(_), ..)) -> m
    False, Some(_) ->
      with_sitting(m, fn(s) {
        Sitting(
          ..s,
          talking: Some(s.pane),
          talk: Chat(..s.talk, scroll: 0),
          numbered: False,
        )
      })
  }
}

/// `esc` in the box: it closes, what was said is kept, and the focus goes
/// back where it was (to the editor, if it had the keys).
fn close_talk(m: Model) -> Model {
  with_sitting(m, fn(s) {
    case s.talking {
      Some(pane) ->
        Sitting(
          ..s,
          talking: None,
          talk: Chat(..s.talk, scroll: 0),
          pane: case list.contains(panes(s), pane) {
            True -> pane
            False -> s.pane
          },
        )
      None -> s
    }
  })
}

/// ↵ in the box: what was typed goes to the coach as a `Talk` turn, with
/// the code as it is this moment; an empty line closes the box.
fn talk_submit(m: Model) -> Model {
  case m.sitting {
    Some(Sitting(talking: Some(_), ..) as s) ->
      case string.trim(s.talk.input.value), talk_waiting(m), m.coach.pending {
        "", _, _ -> close_talk(m)
        _, True, _ -> say(m, "the coach is still answering")
        // A turn the coach must have first: the line waits in the box.
        _, False, Some(coach.FollowUp(..)) | _, False, Some(coach.Clarify(_)) ->
          say(m, "the coach is busy: send it again in a moment")
        text, False, _ -> {
          let now = sys.now_ms()
          let c = on_drill_coach(m.coach, s, now)
          // The code as it is this moment, not as last looked at.
          let c =
            coach.saw(coach.Coach(..c, looked_at: 0), current_code(s), now)
          // Talking is a reason to try a coach that gave up again.
          let c = case c.process {
            coach.Failed(_, reason) ->
              coach.Coach(..c, failures: 0, process: coach.Failed(0, reason))
            _ -> c
          }
          coach.log_here(c, "talk", [#("text", json.string(text))])
          let m =
            Model(..m, coach: coach.want(c, coach.Talk(text)))
            |> with_sitting(fn(s) {
              Sitting(
                ..s,
                talk: Chat(
                  ..s.talk,
                  input: input.state_new(),
                  said: list.append(s.talk.said, [#(True, text)]),
                  scroll: 0,
                ),
              )
            })
          coach_step(m, s, now)
        }
      }
    _ -> m
  }
}

/// The coach's answer to a talk turn, read leniently: into the drill's
/// transcript, open or not, and the strip's history; logged, and on a
/// concept's step counted as help asked for and told to the daemon.
fn talk_answered(
  m: Model,
  reason: coach.Reason,
  text: String,
  is_error: Bool,
  took: Int,
) -> Model {
  let c = m.coach
  let answer = case is_error {
    True -> Error(Nil)
    False -> coach.parse_answer(text)
  }
  case answer {
    Ok(answer) -> {
      coach.log_here(c, "talk_answer", [
        #("text", json.string(answer)),
        #("ms", json.int(took)),
      ])
      let reply = coach.Reply(coach.Answer, None, answer)
      Model(..m, coach: coach.answered(c, reply, sys.now_ms()))
      |> talked(answer)
      |> hinted(reason, reply)
      |> told(reply)
    }
    Error(Nil) -> {
      coach.log_here(
        c,
        case is_error {
          True -> "failed"
          False -> "unreadable"
        },
        [#("text", json.string(string.slice(text, 0, 300)))],
      )
      Model(..m, coach: coach.lost(c))
      |> talked("(no answer came: send it again)")
    }
  }
}

/// The coach's side of the talk, added to the transcript of the drill the
/// coach is on.
fn talked(m: Model, text: String) -> Model {
  with_sitting(m, fn(s) {
    case
      m.coach.drill == Some(coach.drill_id(s.problem.title, s.problem.language))
    {
      True ->
        Sitting(
          ..s,
          talk: Chat(
            ..s.talk,
            said: list.append(s.talk.said, [#(False, text)]),
            scroll: 0,
          ),
        )
      False -> s
    }
  })
}
