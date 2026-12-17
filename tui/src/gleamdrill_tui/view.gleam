//// Drawing: each screen, the drill's panes, the overlays and tmux's status
//// line, in the web app's Catppuccin Mocha colours.
////
//// No key is named here. The hints on a panel's bottom border, the status
//// line's and the `?` overlay are all read from `keymap`.

import etui/buffer.{type Buffer}
import etui/geometry.{
  type Position, type Rect, Fill, Horizontal, Length, Percentage, Vertical,
}
import etui/style.{type Style}
import etui/text
import etui/widgets/input
import fsrs
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import gleamdrill/content/problem
import gleamdrill/content/problems
import gleamdrill/domain/track
import gleamdrill/model as web
import gleamdrill/ui/format
import gleamdrill/ui/tmux/command
import gleamdrill_tui/app.{
  type Model, type Pane, type Sitting, CodePane, OutputPane, PromptPane,
}
import gleamdrill_tui/coach
import gleamdrill_tui/coachd
import gleamdrill_tui/concept
import gleamdrill_tui/editor.{type Editor}
import gleamdrill_tui/highlight
import gleamdrill_tui/keymap
import gleamdrill_tui/keys
import gleamdrill_tui/screen.{Browse, Drill, Queue, Settings, Stats, Study, Tour}
import gleamdrill_tui/store
import gleamdrill_tui/sys
import gleamdrill_tui/term_view
import gleamdrill_tui/theme.{type Theme}
import wire.{type ProblemRef}

// --- looks -----------------------------------------------------------------------

fn look(t: Theme, token: theme.Token) -> Style {
  theme.fg(t, token)
}

fn bold(t: Theme, token: theme.Token) -> Style {
  theme.bold(t, token)
}

/// A paragraph of a pane, in one style, or a line of code in runs of
/// styles. Wrapped to the pane when drawn.
type Line {
  Line(text: String, look: Style)
  /// `text` is the runs' text, joined.
  Spans(text: String, runs: List(#(String, Style)))
}

fn plain(t: Theme, text: String) -> Line {
  Line(text, look(t, theme.Text))
}

fn dim(t: Theme, text: String) -> Line {
  Line(text, look(t, theme.Dim))
}

fn coloured(t: Theme, text: String, token: theme.Token) -> Line {
  Line(text, look(t, token))
}

// --- primitives -----------------------------------------------------------------

/// `love.graphics.print`, clipped to `width` cells.
fn print(
  buf: Buffer,
  x: Int,
  y: Int,
  width: Int,
  s: String,
  st: Style,
) -> Buffer {
  case width <= 0 {
    True -> buf
    False -> buffer.set_string(buf, geometry.Position(x, y), clip(s, width), st)
  }
}

/// `text.truncate`, without segmenting graphemes when the text is ASCII:
/// segmenting is most of a frame's cost, and nearly all text here is ASCII.
fn clip(s: String, width: Int) -> String {
  case is_ascii(s) {
    True ->
      case string.byte_size(s) > width {
        True -> string.slice(s, 0, width - 1) <> "…"
        False -> s
      }
    False -> text.truncate(s, width, "…")
  }
}

@external(javascript, "./sys_ffi.mjs", "isAscii")
fn is_ascii(s: String) -> Bool

fn width_of(s: String) -> Int {
  case is_ascii(s) {
    True -> string.byte_size(s)
    False -> text.cell_width(s)
  }
}

fn fill(buf: Buffer, area: Rect) -> Buffer {
  buffer.clear(buf, area)
}

/// Paragraphs wrapped to the width of `area`, from wrapped row `offset`.
fn wrapped(content: List(Line), width: Int) -> List(Line) {
  use line <- list.flat_map(content)
  case line {
    Spans(_, runs) -> wrapped_runs(runs, width)
    Line(line_text, line_look) -> {
      use row <- list.flat_map(string.split(
        text.expand_tabs(line_text, 4),
        "\n",
      ))
      case row {
        "" -> [Line("", line_look)]
        _ -> list.map(text.wrap(row, int.max(1, width)), Line(_, line_look))
      }
    }
  }
}

/// A line of code wrapped as plain text is, each row keeping its runs'
/// colours.
fn wrapped_runs(runs: List(#(String, Style)), width: Int) -> List(Line) {
  let runs = expand_run_tabs(runs)
  let whole = string.concat(list.map(runs, fn(run) { run.0 }))
  case text.wrap(whole, int.max(1, width)) {
    [] -> [Spans("", [])]
    [one] if one == whole -> [Spans(whole, runs)]
    rows -> {
      let cells =
        list.flat_map(runs, fn(run) {
          list.map(string.to_graphemes(run.0), fn(g) { #(g, run.1) })
        })
      let #(done, _) =
        list.fold(rows, #([], cells), fn(acc, row) {
          let #(done, cells) = acc
          let #(picked, cells) = take_row(string.to_graphemes(row), cells, [])
          #([Spans(row, regroup(picked)), ..done], cells)
        })
      list.reverse(done)
    }
  }
}

/// The styled cells that make `row`, from the front of `cells`. Wrapping
/// drops the spaces at a break, so a cell that isn't the row's next is one
/// of those.
fn take_row(
  row: List(String),
  cells: List(#(String, Style)),
  acc: List(#(String, Style)),
) -> #(List(#(String, Style)), List(#(String, Style))) {
  case row, cells {
    [], _ -> #(list.reverse(acc), cells)
    [g, ..row_rest], [#(c, st), ..cells_rest] if g == c ->
      take_row(row_rest, cells_rest, [#(g, st), ..acc])
    [_, ..], [_, ..cells_rest] -> take_row(row, cells_rest, acc)
    [g, ..row_rest], [] ->
      take_row(row_rest, [], [#(g, style.default_style()), ..acc])
  }
}

/// Cells back into runs: neighbours in one style join.
fn regroup(cells: List(#(String, Style))) -> List(#(String, Style)) {
  list.fold(cells, [], fn(runs, cell) {
    case runs {
      [#(run_text, st), ..rest] if st == cell.1 -> [
        #(run_text <> cell.0, st),
        ..rest
      ]
      _ -> [cell, ..runs]
    }
  })
  |> list.reverse
}

/// Tabs to the next multiple of four columns, as `text.expand_tabs` does a
/// whole line, counted across the runs.
fn expand_run_tabs(runs: List(#(String, Style))) -> List(#(String, Style)) {
  case list.any(runs, fn(run) { string.contains(run.0, "\t") }) {
    False -> runs
    True -> {
      let #(done, _) =
        list.fold(runs, #([], 0), fn(acc, run) {
          let #(done, column) = acc
          let #(parts, column) =
            list.fold(string.to_graphemes(run.0), #([], column), fn(acc, g) {
              let #(parts, column) = acc
              case g {
                "\t" -> {
                  let n = 4 - column % 4
                  #([string.repeat(" ", n), ..parts], column + n)
                }
                _ -> #([g, ..parts], column + text.grapheme_cell_width(g))
              }
            })
          #([#(string.concat(list.reverse(parts)), run.1), ..done], column)
        })
      list.reverse(done)
    }
  }
}

/// Runs printed one after another from `x`, clipped to `width` cells.
fn print_runs(
  buf: Buffer,
  x: Int,
  y: Int,
  width: Int,
  runs: List(#(String, Style)),
) -> Buffer {
  let #(buf, _) =
    list.fold(runs, #(buf, x), fn(acc, run) {
      let #(buf, at) = acc
      let room = x + width - at
      case room > 0 && run.0 != "" {
        True -> #(print(buf, at, y, room, run.0, run.1), at + width_of(run.0))
        False -> #(buf, at)
      }
    })
  buf
}

/// The runs with the first `n` graphemes gone: a line scrolled sideways.
fn drop_runs(runs: List(#(String, Style)), n: Int) -> List(#(String, Style)) {
  case n <= 0, runs {
    True, _ | _, [] -> runs
    False, [#(run_text, st), ..rest] -> {
      let length = string.length(run_text)
      case length <= n {
        True -> drop_runs(rest, n - length)
        False -> [#(string.drop_start(run_text, n), st), ..rest]
      }
    }
  }
}

/// A token's colour: the web editor's Catppuccin Mocha highlight style.
fn token_look(t: Theme, kind: highlight.Kind) -> Style {
  case kind {
    highlight.Plain | highlight.Variable | highlight.Property ->
      look(t, theme.Text)
    highlight.Keyword -> look(t, theme.Accent)
    highlight.Str -> look(t, theme.Success)
    highlight.Comment -> theme.italic(t, theme.Comment)
    highlight.Number | highlight.Atom -> look(t, theme.Attention)
    highlight.TypeName | highlight.Meta -> look(t, theme.Warning)
    highlight.Def -> look(t, theme.Info)
    highlight.Builtin -> look(t, theme.Error)
    highlight.Operator -> look(t, theme.Info)
    highlight.Bracket -> look(t, theme.Bracket)
  }
}

/// `code`'s lines in their colours.
fn coloured_code(
  t: Theme,
  language: problem.Language,
  code: String,
) -> List(List(#(String, Style))) {
  highlight.lines(language, code)
  |> list.map(fn(runs) {
    list.map(runs, fn(run) { #(run.0, token_look(t, run.1)) })
  })
}

fn lines(buf: Buffer, area: Rect, content: List(Line), offset: Int) -> Buffer {
  wrapped(content, area.size.width)
  |> list.drop(offset)
  |> list.take(area.size.height)
  |> list.index_fold(buf, fn(buf, line, i) {
    case line {
      Line(line_text, line_look) ->
        print(
          buf,
          area.position.x,
          area.position.y + i,
          area.size.width,
          line_text,
          line_look,
        )
      Spans(_, runs) ->
        print_runs(
          buf,
          area.position.x,
          area.position.y + i,
          area.size.width,
          runs,
        )
    }
  })
}

/// A rounded panel; the area inside it, a column in from each border. `foot`
/// goes on its bottom border: the keys that work in it, as a border stays
/// put when what is inside scrolls.
///
/// Drawn a row at a time: etui's `block` sets each border cell on its own,
/// which costs a copy of the whole frame per cell.
fn framed(
  t: Theme,
  buf: Buffer,
  area: Rect,
  title: String,
  foot: String,
  active: Bool,
) -> #(Buffer, Rect) {
  let x = area.position.x
  let y = area.position.y
  let w = area.size.width
  let h = area.size.height
  case w < 4 || h < 2 {
    True -> #(buf, geometry.rect_new(x, y, 0, 0))
    False -> {
      let edge =
        look(t, case active {
          True -> theme.Accent
          False -> theme.Border
        })
      let label = clip(" " <> title <> " ", w - 4)
      let top =
        "╭─" <> label <> string.repeat("─", w - 3 - width_of(label)) <> "╮"
      let bottom = "╰" <> string.repeat("─", w - 2) <> "╯"
      let buf =
        buf
        |> buffer.set_string(geometry.Position(x, y), top, edge)
        |> buffer.set_string(geometry.Position(x, y + h - 1), bottom, edge)
        |> buffer.set_string(geometry.Position(x + 2, y), label, case active {
          True -> bold(t, theme.Accent)
          False -> look(t, theme.Subtle)
        })
      let buf = case foot {
        "" -> buf
        _ -> {
          let note = clip(" " <> foot <> " ", w - 4)
          buffer.set_string(
            buf,
            geometry.Position(x + w - 2 - width_of(note), y + h - 1),
            note,
            look(t, theme.Subtle),
          )
        }
      }
      let buf =
        list.repeat(Nil, h - 2)
        |> list.index_fold(buf, fn(buf, _, i) {
          buf
          |> buffer.set_string(geometry.Position(x, y + 1 + i), "│", edge)
          |> buffer.set_string(
            geometry.Position(x + w - 1, y + 1 + i),
            "│",
            edge,
          )
        })
      #(buf, geometry.rect_new(x + 2, y + 1, w - 4, h - 2))
    }
  }
}

fn spinner(m: Model) -> String {
  let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
  let at = { m.clock / 80 } % list.length(frames)
  list.drop(frames, at)
  |> list.first
  |> option.from_result
  |> option.unwrap("·")
}

/// A selectable list, scrolled to keep the cursor on screen. Each row is
/// its columns, already padded.
fn rows(
  t: Theme,
  buf: Buffer,
  area: Rect,
  items: List(a),
  row: fn(a) -> List(#(String, theme.Token)),
  cursor: Int,
) -> Buffer {
  let height = area.size.height
  let offset = int.max(0, cursor - height + 1)
  items
  |> list.drop(offset)
  |> list.take(height)
  |> list.index_fold(buf, fn(buf, item, i) {
    let columns = row(item)
    let y = area.position.y + i
    let selected = i + offset == cursor
    let in_row = fn(token) {
      case selected {
        True -> theme.selected(t, token)
        False -> look(t, token)
      }
    }
    let buf = case selected {
      True ->
        print(
          buf,
          area.position.x,
          y,
          area.size.width,
          string.repeat(" ", area.size.width),
          in_row(theme.Text),
        )
      False -> buf
    }
    let marker = case selected {
      True -> "▶ "
      False -> "  "
    }
    let buf =
      print(buf, area.position.x, y, 2, marker, case selected {
        True -> theme.selected_bold(t, theme.Accent)
        False -> bold(t, theme.Accent)
      })
    let #(buf, _) =
      list.fold(columns, #(buf, area.position.x + 2), fn(acc, column) {
        let #(buf, x) = acc
        let #(cell, colour) = column
        let room = area.position.x + area.size.width - x
        #(print(buf, x, y, room, cell, in_row(colour)), x + width_of(cell))
      })
    buf
  })
}

fn pad(s: String, width: Int) -> String {
  let s = clip(s, width - 1)
  case is_ascii(s) {
    True -> string.pad_end(s, width, " ")
    False -> text.pad_right(s, width)
  }
}

fn difficulty(ref: ProblemRef) -> #(String, theme.Token) {
  case problems.difficulty_of(ref) {
    Some(problem.Easy) -> #("Easy", theme.Success)
    Some(problem.Medium) -> #("Medium", theme.Warning)
    Some(problem.Hard) -> #("Hard", theme.Error)
    None -> #("", theme.Dim)
  }
}

fn card_state(m: Model, ref: ProblemRef) -> #(String, theme.Token) {
  case web.card_for(m.shared, ref) {
    None -> #("", theme.Dim)
    Some(card) if card.suspended -> #("parked", theme.Dim)
    Some(card) if card.reps == 0 -> #("new", theme.Info)
    Some(card) ->
      case fsrs.interval_seconds(card.card, timestamp.system_time()) {
        seconds if seconds <= 0 -> #("due", theme.Attention)
        seconds -> #("in " <> format.interval(seconds), theme.Success)
      }
  }
}

fn ref_row(m: Model, ref: ProblemRef) -> List(#(String, theme.Token)) {
  let #(state, state_colour) = card_state(m, ref)
  let #(level, level_colour) = difficulty(ref)
  [
    #(pad(state, 9), state_colour),
    #(pad(ref.subcategory, 24), theme.Subtle),
    #(pad(ref.title, 46), theme.Text),
    #(level, level_colour),
  ]
}

// --- the frame ------------------------------------------------------------------

pub fn draw(m: Model, screen: Rect) -> #(Buffer, Option(Position)) {
  let assert [body, status] =
    geometry.split(Vertical, screen, [Fill, Length(1)])
  let buf = buffer.buffer_new(screen)
  let #(buf, editor_cursor) = case m.screen {
    Study -> #(study(buf, body, m), None)
    Browse -> #(browse(buf, body, m), None)
    Queue -> #(queue_window(buf, body, m), None)
    Stats -> #(stats(buf, body, m), None)
    Tour -> #(tour(buf, body, m), None)
    Settings -> #(settings(buf, body, m), None)
    Drill -> drill(buf, body, m)
  }
  // An overlay over the editor has the keys, so the cursor goes with them.
  let editor_cursor = case m.chooser, m.help, m.concepts {
    None, None, None -> editor_cursor
    _, _, _ -> None
  }
  let buf = case m.chooser {
    Some(chooser) -> chooser_view(buf, screen, m, chooser)
    None -> buf
  }
  let buf = case m.concepts {
    Some(cursor) -> concepts_view(buf, screen, m, cursor)
    None -> buf
  }
  let buf = case m.help {
    Some(scroll) -> help(buf, screen, m, scroll)
    None -> buf
  }
  let #(buf, login_cursor) = case m.login {
    Some(login) -> login_view(buf, screen, m, login)
    None -> #(buf, None)
  }
  let #(buf, prompt_cursor) = status_line(buf, status, m)
  #(buf, prompt_cursor |> option.or(login_cursor) |> option.or(editor_cursor))
}

// --- the windows ----------------------------------------------------------------

fn prefix_name(m: Model) -> String {
  keys.tmux_name(m.prefix_key)
}

/// `j/k move`: a row of the keymap as a hint.
fn hint(row: keymap.Row) -> String {
  case row.label {
    "" -> row.hint
    label -> label <> " " <> row.hint
  }
}

/// The keys of `ctx` that belong on its panel's bottom border.
fn border(m: Model, ctx: keymap.Context) -> String {
  keymap.hints(ctx, m.prefix_key, keymap.Border)
  |> coach_hints(m)
  |> list.map(hint)
  |> string.join(" · ")
}

/// With the coach off, its keys aren't hinted at: they would only say so.
fn coach_hints(rows: List(keymap.Row), m: Model) -> List(keymap.Row) {
  case coach.is_off(m.coach) {
    False -> rows
    True -> list.filter(rows, fn(row) { row.hint != "coach" })
  }
}

/// `f follow-up` only while a follow-up is kept for asking.
fn follow_up_hints(rows: List(keymap.Row), m: Model) -> List(keymap.Row) {
  case app.follow_up_kept(m) {
    True -> rows
    False -> list.filter(rows, fn(row) { row.hint != "follow-up" })
  }
}

/// The page's own keys, for the border of its panel.
fn page_hints(m: Model) -> String {
  border(m, app.hint_context(m))
}

/// The key that does `action` in `ctx`, for a sentence that names it.
fn key(m: Model, ctx: keymap.Context, action: keymap.Action) -> String {
  keymap.key_for(ctx, m.prefix_key, action)
}

fn title(m: Model, window: String) -> String {
  track.label(m.shared.active_track) <> " · " <> window
}

/// " Next due in 4m." for the soonest reviewed card, when there is one.
fn next_due(m: Model) -> String {
  case list.find(app.queued(m), fn(card) { card.reps > 0 }) {
    Ok(card) ->
      " Next due in "
      <> format.interval(fsrs.interval_seconds(card.card, m.shared.now))
      <> "."
    Error(Nil) -> ""
  }
}

fn study(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "study"), page_hints(m), True)
  case m.loading {
    True -> lines(buf, inner, [dim(t, spinner(m) <> " loading your cards…")], 0)
    False -> {
      let refs = app.today(m)
      let today = m.shared.today
      let due = list.count(refs, fn(ref) { web.is_due(m.shared, ref) })
      let held = app.held_back(m)
      let more = case held {
        0 -> ""
        _ ->
          int.to_string(held)
          <> " queued past today's limit: "
          <> key(m, keymap.StudyList, keymap.StudyMore)
          <> " studies "
          <> int.to_string(int.min(held, app.study_more))
          <> " more"
      }
      let header = [
        Line(
          int.to_string(due)
            <> " due · "
            <> int.to_string(list.length(refs) - due)
            <> " new  ·  today: "
            <> int.to_string(today.reviews_done)
            <> " reviewed, "
            <> int.to_string(today.new_introduced)
            <> " new seen",
          bold(t, theme.Text),
        ),
        dim(t, more),
        plain(t, ""),
      ]
      let buf = lines(buf, inner, header, 0)
      let list_area =
        geometry.rect_new(
          inner.position.x,
          inner.position.y + 3,
          inner.size.width,
          int.max(0, inner.size.height - 3),
        )
      case refs {
        [] ->
          lines(
            buf,
            list_area,
            [
              plain(t, "Nothing to study right now." <> next_due(m)),
              plain(t, ""),
              dim(
                t,
                pad(key(m, keymap.StudyList, keymap.StarterSet), 9)
                  <> "queue a starter set of easy drills",
              ),
              dim(
                t,
                pad(app.window_keys(m, Browse), 9)
                  <> "browse every drill; "
                  <> key(m, keymap.BrowseList, keymap.Add)
                  <> " adds one, "
                  <> key(m, keymap.BrowseList, keymap.AddAll)
                  <> " all shown",
              ),
              dim(
                t,
                pad(
                  prefix_name(m)
                    <> " "
                    <> key(
                    m,
                    keymap.Prefixed,
                    keymap.Run(command.ChooseSession),
                  ),
                  9,
                )
                  <> "pick another track",
              ),
            ],
            0,
          )
        _ ->
          rows(
            t,
            buf,
            list_area,
            refs,
            ref_row(m, _),
            int.min(m.study_cursor, list.length(refs) - 1),
          )
      }
    }
  }
}

fn browse(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "browse"), page_hints(m), True)
  let refs = app.browse_refs(m)
  let filter = case m.browse.typing, m.browse.filter {
    True, text -> Line("/" <> text <> "▏", bold(t, theme.Accent))
    False, "" -> dim(t, plural(list.length(refs), "drill"))
    False, text ->
      Line(
        "/" <> text <> "  (" <> int.to_string(list.length(refs)) <> ")",
        look(t, theme.Accent),
      )
  }
  let buf = lines(buf, inner, [filter], 0)
  rows(
    t,
    buf,
    geometry.rect_new(
      inner.position.x,
      inner.position.y + 2,
      inner.size.width,
      int.max(0, inner.size.height - 2),
    ),
    refs,
    ref_row(m, _),
    m.browse.cursor,
  )
}

fn queue_window(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "queue"), page_hints(m), True)
  let cards = app.queued(m)
  case cards {
    [] ->
      lines(
        buf,
        inner,
        [
          plain(t, "The queue is empty."),
          dim(
            t,
            app.window_keys(m, Browse)
              <> " to browse and "
              <> key(m, keymap.BrowseList, keymap.Add)
              <> " to add, or "
              <> key(m, keymap.StudyList, keymap.StarterSet)
              <> " on the study window.",
          ),
        ],
        0,
      )
    _ -> {
      let buf =
        lines(buf, inner, [dim(t, plural(list.length(cards), "card"))], 0)
      rows(
        t,
        buf,
        geometry.rect_new(
          inner.position.x,
          inner.position.y + 2,
          inner.size.width,
          int.max(0, inner.size.height - 2),
        ),
        cards,
        fn(card: wire.CardState) {
          list.append(ref_row(m, card.problem), [
            #(
              "  "
                <> plural(card.reps, "rep")
                <> case card.lapses {
                0 -> ""
                n -> ", " <> plural(n, "lapse")
              },
              theme.Dim,
            ),
          ])
        },
        m.queue_cursor,
      )
    }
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

fn stats(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "stats"), page_hints(m), True)
  let content = case m.stats {
    None -> [dim(t, spinner(m) <> " loading…")]
    Some(Error(reason)) -> [coloured(t, reason, theme.Error)]
    Some(Ok(s)) -> {
      let retention = case s.mature_reviews {
        0 -> "—"
        n -> int.to_string(s.mature_correct * 100 / n) <> "%"
      }
      let counts =
        list.map(s.state_counts, fn(pair) {
          state_name(pair.0) <> " " <> int.to_string(pair.1)
        })
        |> string.join(" · ")
      let week =
        s.forecast
        |> list.filter(fn(pair) { pair.0 < 7 })
        |> list.map(fn(pair) {
          case pair.0 {
            0 -> "today"
            1 -> "tomorrow"
            n -> "+" <> int.to_string(n) <> "d"
          }
          <> " "
          <> int.to_string(pair.1)
        })
        |> string.join(" · ")
      let recent =
        s.history
        |> list.filter(fn(day) { day.days_ago < 14 })
        |> list.sort(fn(a, b) { int.compare(b.days_ago, a.days_ago) })
        |> list.map(fn(day) {
          case day.total {
            0 -> "·"
            n if day.correct * 2 >= n -> "▆"
            _ -> "▂"
          }
        })
        |> string.concat
      [
        Line("streak " <> plural(s.streak_days, "day"), bold(t, theme.Text)),
        plain(t, ""),
        plain(t, "reviews       " <> int.to_string(s.total_reviews)),
        plain(t, "retention     " <> retention <> "  (graduated cards)"),
        plain(t, "cards         " <> counts),
        plain(t, "due this week " <> week),
        plain(t, "last 14 days  " <> recent),
        plain(t, ""),
        dim(t, "the full charts are on the web"),
      ]
    }
  }
  lines(buf, inner, content, 0)
}

fn state_name(code: Int) -> String {
  case code {
    0 -> "new"
    1 -> "learning"
    2 -> "review"
    3 -> "relearning"
    _ -> "other"
  }
}

fn tour(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "tour"), page_hints(m), True)
  lines(
    buf,
    inner,
    [
      plain(t, "The Gleam language tour lives in the browser:"),
      coloured(t, store.api_base() <> "/tour", theme.Info),
      plain(t, ""),
      dim(t, "Its lessons compile Gleam in the page as you type."),
    ],
    0,
  )
}

fn settings(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) = framed(t, buf, area, "settings", page_hints(m), True)
  let account = case m.shared.mode, m.shared.user {
    web.Account(_), Some(user) -> [
      plain(t, "signed in as " <> user.email),
      dim(t, "your progress stays on the server"),
    ]
    web.Account(_), None -> [plain(t, "signed in")]
    web.Guest, _ -> [
      plain(t, "guest: progress lives on this machine"),
      dim(t, store.guest_file()),
      dim(t, "sign in to sync with the web app"),
    ]
  }
  let editor = case app.editor() {
    Ok(program) -> program
    Error(Nil) -> "none found: set $EDITOR"
  }
  lines(
    buf,
    inner,
    list.flatten([
      [Line("account", bold(t, theme.Accent))],
      account,
      [
        plain(t, ""),
        Line("this machine", bold(t, theme.Accent)),
        plain(t, "server     " <> store.api_base() <> "   (GLEAMDRILL_API)"),
        plain(t, "editor     " <> editor <> "   ($VISUAL, $EDITOR)"),
        plain(
          t,
          "prefix     "
            <> keys.tmux_name(m.prefix_key)
            <> "   (GLEAMDRILL_PREFIX)",
        ),
        plain(t, ""),
        Line("scheduler", bold(t, theme.Accent)),
        plain(
          t,
          app.limits_text(m.shared.settings)
            <> " in "
            <> track.label(m.shared.active_track),
        ),
        case m.shared.mode {
          web.Guest -> dim(t, "in steps of 5 new and 50 reviews")
          web.Account(_) ->
            dim(t, "change these on the web; the terminal schedules with them")
        },
        plain(t, ""),
        Line("concepts", bold(t, theme.Accent)),
        plain(t, concept_scheduler_text(m.guest.concepts.settings)),
        plain(t, app.chat_text(m.guest.concepts.settings)),
        dim(
          t,
          "one card per concept, on this machine; the steps and the cap are set in "
            <> store.guest_file()
            <> " under \"concepts\".\"settings\" (learningSteps, relearningSteps in minutes, maximumDays)",
        ),
      ],
    ]),
    0,
  )
}

fn concept_scheduler_text(s: concept.Settings) -> String {
  "learning "
  <> concept.minutes_text(s.learning_steps)
  <> " · relearning "
  <> concept.minutes_text(s.relearning_steps)
  <> " · at most "
  <> plural(s.maximum_days, "day")
}

/// The concepts, each with its score and help level (the daemon's), and
/// when it is due.
fn concepts_view(buf: Buffer, screen: Rect, m: Model, cursor: Int) -> Buffer {
  let t = m.theme
  let moment = timestamp.system_time()
  let entries = app.concept_rows(m)
  let #(buf, inner) =
    popup(
      t,
      buf,
      screen,
      76,
      list.length(entries) + 9,
      "concepts",
      border(m, keymap.ConceptList),
    )
  // The group shown, which of how many, and the one `s` goes to.
  let all_groups = concept.groups()
  let place =
    list.index_map(all_groups, fn(g, i) { #(g, i + 1) })
    |> list.key_find(m.concept_group)
    |> result.unwrap(1)
  let others = case list.length(all_groups) {
    n if n > 1 ->
      "  "
      <> int.to_string(place)
      <> "/"
      <> int.to_string(n)
      <> " · next: "
      <> concept.next_group(m.concept_group)
    _ -> ""
  }
  let buf =
    print(
      buf,
      inner.position.x,
      inner.position.y,
      inner.size.width,
      m.concept_group,
      bold(t, theme.Accent),
    )
  let buf =
    print(
      buf,
      inner.position.x + width_of(m.concept_group),
      inner.position.y,
      inner.size.width - width_of(m.concept_group),
      others,
      look(t, theme.Dim),
    )
  let top = inner.position.y + 2
  let buf =
    rows(
      t,
      buf,
      geometry.rect_new(
        inner.position.x,
        top,
        inner.size.width,
        list.length(entries),
      ),
      entries,
      fn(entry) {
        let #(c, card) = entry
        let #(due, colour) = case card {
          None -> #("new", theme.Info)
          Some(card) ->
            case fsrs.interval_seconds(card.card, moment) {
              seconds if seconds <= 0 -> #("due now", theme.Success)
              seconds -> #("due " <> concept.due_text(seconds), theme.Subtle)
            }
        }
        let state = app.concept_state(m, c.id)
        [
          #(pad(c.title, 26), theme.Text),
          #(pad("· " <> coachd.row_text(state), 18), case state {
            Some(_) -> theme.Accent
            None -> theme.Dim
          }),
          #(pad(plural(list.length(c.steps), "step"), 10), theme.Dim),
          #(due, colour),
        ]
      },
      cursor,
    )
  let summary = case list.drop(entries, cursor) |> list.first {
    Ok(#(c, _)) -> [plain(t, ""), dim(t, c.summary)]
    Error(Nil) -> []
  }
  lines(
    buf,
    geometry.rect_new(
      inner.position.x,
      top + list.length(entries),
      inner.size.width,
      int.max(0, inner.size.height - 2 - list.length(entries)),
    ),
    list.flatten([
      summary,
      [
        dim(
          t,
          "a session: 3-4 steps, weakest first, each rated 0-10 as it ends",
        ),
      ],
      case coachd.is_off(m.coachd) {
        True -> [
          dim(t, "coach daemon off: no scores (events kept for its next start)"),
        ]
        False -> []
      },
    ]),
    0,
  )
}

// --- the drill ------------------------------------------------------------------

fn drill(buf: Buffer, area: Rect, m: Model) -> #(Buffer, Option(Position)) {
  let t = m.theme
  case m.sitting {
    None -> #(
      lines(
        buf,
        area,
        [
          dim(
            t,
            "No sitting. "
              <> key(m, keymap.StudyList, keymap.StartSitting)
              <> " on the study window starts one.",
          ),
        ],
        0,
      ),
      None,
    )
    Some(app.Sitting(done: True, concept: Some(session), ..)) -> #(
      concept_summary(buf, area, m, session),
      None,
    )
    Some(s) if s.done -> #(summary(buf, area, m, s), None)
    Some(s) if s.waiting -> #(waiting(buf, area, m, s), None)
    Some(
      app.Sitting(concept: Some(app.Session(asking: True, ..) as session), ..) as s,
    ) -> #(concept_rating(buf, area, m, s, session), None)
    Some(s) -> {
      let up = app.panes(s)
      let layout = app.layout(m, s, area)
      let buf = case layout.strip {
        Some(row) -> prompt_strip(buf, row, m, s)
        None -> buf
      }
      let buf = case layout.tabs {
        Some(row) -> pane_tabs(buf, row, m, s, up)
        None -> buf
      }
      let buf = case layout.coach {
        Some(rect) -> coach_strip(buf, rect, m, s)
        None -> buf
      }
      let drawn =
        list.fold(layout.panes, #(buf, None), fn(acc, pair) {
          let #(buf, cursor) = acc
          let #(pane, rect) = pair
          let number =
            list.index_map(up, fn(p, i) { #(p, i) })
            |> list.key_find(pane)
            |> option.from_result
          let #(buf, here) = pane_view(buf, rect, m, s, pane, number)
          #(buf, option.or(cursor, here))
        })
      // The check for understanding stands where the code will be.
      case s.chat {
        Some(chat) -> {
          let #(buf, _) = drawn
          let column =
            list.filter_map(layout.panes, fn(pair) {
              case pair.0 {
                PromptPane -> Error(Nil)
                _ -> Ok(pair.1)
              }
            })
            |> list.append(option.values([layout.coach]))
          chat_view(buf, bounds(column, area), m, chat)
        }
        None ->
          case s.concept {
            Some(app.Session(leaving: True, ..) as session) -> {
              let #(buf, _) = drawn
              #(leave_view(buf, area, m, session), None)
            }
            _ -> drawn
          }
      }
    }
  }
}

/// `esc` on a concept step: end the session and save, or keep going.
fn leave_view(
  buf: Buffer,
  area: Rect,
  m: Model,
  session: app.Session,
) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    popup(
      t,
      buf,
      area,
      64,
      6,
      "leave " <> session.title,
      // Its two keys, as the footer has them.
      keymap.hints(keymap.ConceptLeave, m.prefix_key, keymap.Footer)
        |> list.filter(fn(row) { row.label != "?" && row.keys != [] })
        |> list.map(hint)
        |> string.join(" · "),
    )
  let rated = list.count(session.finished, fn(f) { f.rating != None })
  lines(
    buf,
    inner,
    [
      Line("End this session?", bold(t, theme.Accent)),
      dim(t, case rated {
        0 -> "nothing rated yet: ↵ leaves, and the session waits for you"
        n ->
          plural(n, "question") <> " rated: ↵ reviews the card, shows the score"
      }),
      dim(t, "an open question with runs is left unrated"),
    ],
    0,
  )
}

/// The smallest rect holding all of `rects`; `fallback` when there are none.
fn bounds(rects: List(Rect), fallback: Rect) -> Rect {
  case rects {
    [] -> fallback
    [first, ..] -> {
      let edge = fn(r: Rect) {
        #(
          r.position.x,
          r.position.y,
          r.position.x + r.size.width,
          r.position.y + r.size.height,
        )
      }
      let #(x0, y0, x1, y1) =
        list.fold(rects, edge(first), fn(acc, r) {
          let #(x0, y0, x1, y1) = edge(r)
          #(
            int.min(acc.0, x0),
            int.min(acc.1, y0),
            int.max(acc.2, x1),
            int.max(acc.3, y1),
          )
        })
      geometry.rect_new(x0, y0, x1 - x0, y1 - y0)
    }
  }
}

/// The check for understanding: what was said, newest at the bottom, and
/// the line being typed under it.
fn chat_view(
  buf: Buffer,
  area: Rect,
  m: Model,
  chat: app.Chat,
) -> #(Buffer, Option(Position)) {
  let t = m.theme
  let #(buf, inner) =
    framed(
      t,
      fill(buf, area),
      area,
      "check for understanding",
      border(m, keymap.DrillChat),
      True,
    )
  let w = inner.size.width
  let intro = [
    Line(
      "Before the code: say the problem back in your own words, and ask what you would ask an interviewer.",
      bold(t, theme.Text),
    ),
    dim(
      t,
      "The coach answers from the prompt and the tests, never with the approach.",
    ),
    plain(t, ""),
  ]
  let said =
    list.map(chat.said, fn(entry) {
      case entry {
        #(True, text) -> Line("you · " <> text, look(t, theme.Text))
        #(False, text) -> Line("coach · " <> text, look(t, theme.Info))
      }
    })
  let status = case app.chat_waiting(m), m.coach.process {
    True, _ -> [
      Line(spinner(m) <> " the coach is answering…", look(t, theme.Accent)),
    ]
    False, coach.Failed(_, reason) -> [dim(t, "coach: " <> reason)]
    False, _ -> []
  }
  let room = int.max(0, inner.size.height - 2)
  let body = wrapped(list.flatten([intro, said, status]), w)
  // Newest at the bottom: the intro scrolls away first.
  let body = list.drop(body, int.max(0, list.length(body) - room))
  let buf =
    lines(
      buf,
      geometry.rect_new(inner.position.x, inner.position.y, w, room),
      body,
      0,
    )
  let y = inner.position.y + inner.size.height - 1
  let widget =
    app.chat_widget()
    |> input.with_colors(theme.colour(t, theme.Text), style.Default)
  let buf =
    input.render(
      buf,
      geometry.rect_new(inner.position.x, y, w, 1),
      widget,
      chat.input,
    )
  let x =
    inner.position.x
    + width_of(widget.prompt)
    + int.min(chat.input.cursor, int.max(0, w - width_of(widget.prompt) - 1))
  #(buf, Some(geometry.Position(x, y)))
}

/// A question of a concept session is over: how well is it understood now?
fn concept_rating(
  buf: Buffer,
  area: Rect,
  m: Model,
  s: Sitting,
  session: app.Session,
) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(
      t,
      buf,
      area,
      "concept · "
        <> session.title
        <> " · question "
        <> int.to_string(s.index + 1)
        <> "/"
        <> int.to_string(list.length(s.refs)),
      page_hints(m),
      True,
    )
  let how =
    [
      Some(case session.runs_to_pass {
        Some(n) -> "passed on run " <> int.to_string(n)
        None -> "not passed"
      }),
      Some(plural(session.runs, "run")),
      case session.asked_hints + session.auto_hints {
        0 -> None
        n -> Some(plural(n, "hint"))
      },
      case s.peeked {
        True -> Some("solution shown")
        False -> None
      },
    ]
    |> option.values
    |> string.join(" · ")
  let mark = case session.passed {
    True -> "✓ "
    False -> "✗ "
  }
  let content =
    list.flatten([
      [
        Line(
          mark <> s.problem.title,
          bold(t, case session.passed {
            True -> theme.Success
            False -> theme.Attention
          }),
        ),
        dim(t, how),
      ],
      // How its follow-ups went.
      list.map(app.follow_up_outcomes(m), fn(pair) {
        let #(mark, colour, said) = case pair.1 {
          "met_already" -> #("✓", theme.Success, "already met")
          "passed" -> #("✓", theme.Success, "passed")
          "failed" -> #("✗", theme.Attention, "not passed")
          _ -> #("·", theme.Dim, "declined")
        }
        Line(
          "  " <> mark <> " follow-up, " <> pair.0 <> ": " <> said,
          look(t, colour),
        )
      }),
      [
        plain(t, ""),
        Line("How well do you understand this now?", bold(t, theme.Accent)),
        plain(t, ""),
        plain(t, "  0   I couldn't have solved it."),
        plain(t, "  5   I knew the idea but needed help with the code."),
        plain(t, "  10  I knew the idea and remembered all of it."),
        plain(t, ""),
        dim(t, "0-9, or t for 10"),
      ],
      case session.played {
        [] -> []
        _ -> [
          plain(t, ""),
          dim(t, "earlier in this session:"),
          ..step_lines(t, session)
        ]
      },
    ])
  lines(buf, inner, content, 0)
}

fn step_lines(t: Theme, session: app.Session) -> List(Line) {
  list.reverse(session.played)
  |> list.map(fn(r) {
    let mark = case r.passed {
      True -> "✓ "
      False -> "✗ "
    }
    let notes =
      [
        Some(case r.rating {
          Some(n) -> "rated " <> int.to_string(n)
          None -> "skipped"
        }),
        Some(plural(r.runs, "run")),
        case r.hints {
          0 -> None
          n -> Some(plural(n, "hint"))
        },
        case r.asked {
          0 -> None
          n -> Some(plural(n, "question"))
        },
        case r.peeked {
          True -> Some("solution shown")
          False -> None
        },
      ]
      |> option.values
      |> string.join(" · ")
    coloured(t, pad(mark <> r.title, 52) <> notes, case r.passed {
      True -> theme.Text
      False -> theme.Attention
    })
  })
}

/// A concept session is over: the card's rating and when it is due, the
/// score before and after with the help level now, and how the questions
/// went.
fn concept_summary(
  buf: Buffer,
  area: Rect,
  m: Model,
  session: app.Session,
) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, "concept · " <> session.title, page_hints(m), True)
  let head = case session.ended, session.ending {
    Some(ended), _ ->
      session.title
      <> ": "
      <> concept.rating_name(ended.rating)
      <> " · due "
      <> concept.due_text(ended.seconds)
    None, Some(_) -> session.title <> ": " <> spinner(m) <> " scoring…"
    None, None -> session.title <> ": nothing rated, the card is as it was"
  }
  let detail = case session.ended {
    Some(ended) -> [
      case ended.score {
        Some(#(before, after, help)) ->
          Line(
            "score "
              <> coachd.percent(before)
              <> " → "
              <> coachd.percent(after)
              <> " · help now "
              <> int.to_string(help),
            bold(t, theme.Accent),
          )
        None -> dim(t, "score — (coach daemon off)")
      },
      dim(
        t,
        "graded by the mean "
          <> case ended.evidence {
          True -> "evidence "
          False -> "rating / 10 "
        }
          <> float_text(ended.mean)
          <> ": below .4 again, .6 hard, .85 good, else easy",
      ),
    ]
    None -> []
  }
  lines(
    buf,
    inner,
    list.flatten([
      [Line(head, bold(t, theme.Success))],
      detail,
      [plain(t, "")],
      step_lines(t, session),
      [
        plain(t, ""),
        dim(
          t,
          "Each question was rated as it ended; the concept's card is the unit. "
            <> "The next session picks its steps from how these went.",
        ),
      ],
    ]),
    0,
  )
}

/// `0.73`: two places.
fn float_text(x: Float) -> String {
  let hundredths = float.round(x *. 100.0)
  let whole = hundredths / 100
  let rest = hundredths % 100
  int.to_string(whole)
  <> "."
  <> case rest < 10 {
    True -> "0" <> int.to_string(rest)
    False -> int.to_string(rest)
  }
}

/// Narrower than this, the drill shows one pane at a time and the status
/// line names only the current window.
const narrow_width = app.narrow_width

/// The prompt folded away: the drill's title and place on one row, and the
/// key that opens it again.
fn prompt_strip(buf: Buffer, area: Rect, m: Model, s: Sitting) -> Buffer {
  let t = m.theme
  let x = area.position.x
  let y = area.position.y
  let w = area.size.width
  let place =
    " "
    <> int.to_string(s.index + 1)
    <> "/"
    <> int.to_string(list.length(s.refs))
  let #(level, level_colour) = difficulty(s.ref)
  let open = key(m, open_drill_hint(s), keymap.TogglePrompt)
  let tail = case open {
    "" -> keys.tmux_name(m.prefix_key) <> " P shows the prompt"
    k -> k <> " shows the prompt"
  }
  let buf = print(buf, x, y, w, "▸ " <> s.problem.title, bold(t, theme.Text))
  let used = width_of("▸ " <> s.problem.title)
  let buf = print(buf, x + used, y, w - used, place, look(t, theme.Dim))
  let used = used + width_of(place)
  let buf = case level {
    "" -> buf
    _ -> print(buf, x + used + 2, y, w - used - 2, level, look(t, level_colour))
  }
  let tail_x = x + w - width_of(tail)
  case tail_x > x + used + width_of(level) + 4 {
    True -> print(buf, tail_x, y, w, tail, look(t, theme.Dim))
    False -> buf
  }
}

/// The context whose `p` folds the prompt: the drill's own, whatever has
/// the keys now.
fn open_drill_hint(s: Sitting) -> keymap.Context {
  case s.problem.quiz, s.concept {
    _, Some(_) -> keymap.DrillStep(revealed: False)
    Some(_), None -> keymap.DrillQuiz
    None, None -> keymap.DrillCode(has_check: True, revealed: False)
  }
}

/// `prompt  [code]  output   tab`: which pane is up, on a narrow screen.
fn pane_tabs(
  buf: Buffer,
  area: Rect,
  m: Model,
  s: Sitting,
  up: List(Pane),
) -> Buffer {
  let t = m.theme
  let #(buf, x) =
    list.fold(up, #(buf, area.position.x), fn(acc, pane) {
      let #(buf, x) = acc
      let label = " " <> app.pane_name(pane) <> " "
      let st = case pane == s.pane {
        True -> theme.chip(t, theme.Accent)
        False -> look(t, theme.Subtle)
      }
      #(
        print(
          buf,
          x,
          area.position.y,
          area.position.x + area.size.width - x,
          label,
          st,
        ),
        x + width_of(label) + 1,
      )
    })
  print(
    buf,
    x + 1,
    area.position.y,
    area.position.x + area.size.width - x - 1,
    case app.context(m) {
      // Tab is the editor's.
      keymap.DrillTerminal -> keys.tmux_name(m.prefix_key) <> " o switches"
      _ -> key(m, keymap.DrillQuiz, keymap.NextPane) <> " switches"
    },
    look(t, theme.Dim),
  )
}

fn pane_view(
  buf: Buffer,
  area: Rect,
  m: Model,
  s: Sitting,
  pane: Pane,
  number: Option(Int),
) -> #(Buffer, Option(Position)) {
  let t = m.theme
  let label = case s.numbered, number {
    True, Some(n) -> int.to_string(n) <> " · " <> app.pane_name(pane)
    _, _ -> app.pane_name(pane)
  }
  let label = case pane {
    PromptPane ->
      label
      <> " · "
      <> int.to_string(s.index + 1)
      <> "/"
      <> int.to_string(list.length(s.refs))
    CodePane if s.revealed ->
      case shown_solution(s) {
        Ok(#(n, count, solution)) ->
          label
          <> " · solution "
          <> int.to_string(n + 1)
          <> "/"
          <> int.to_string(count)
          <> " · "
          <> solution.label
        Error(Nil) -> label <> " · solution"
      }
    CodePane if s.term != None && !s.revealed ->
      case s.term {
        Some(t) -> label <> " · " <> t.name
        None -> label
      }
    CodePane if s.editing != None -> label <> " · editing"
    _ -> label
  }
  // The drill's keys sit on the pane that has the focus.
  let foot = case s.pane == pane {
    True -> page_hints(m)
    False -> ""
  }
  let #(buf, inner) = framed(t, buf, area, label, foot, s.pane == pane)
  let #(prompt_scroll, code_scroll, output_scroll) = s.scroll
  case pane, s.editing, s.term {
    CodePane, _, Some(t) if !s.revealed ->
      term_view.draw(
        buf,
        app.term_area(area),
        t.id,
        s.pane == CodePane && m.help == None && m.chooser == None,
      )
    CodePane, Some(e), _ if !s.revealed ->
      editor_view(t, buf, inner, e, s.problem.language, s.pane == CodePane)
    PromptPane, _, _ -> #(
      lines(buf, inner, prompt_lines(t, s), prompt_scroll),
      None,
    )
    CodePane, _, _ -> #(
      lines(buf, inner, code_lines(t, s, marked_line(m, s)), code_scroll),
      None,
    )
    OutputPane, _, _ -> #(
      lines(buf, inner, output_lines(m, s), output_scroll),
      None,
    )
  }
}

/// The built-in editor: numbered lines, unwrapped, scrolled so the cursor
/// is on screen, and the cursor itself while the pane is current.
fn editor_view(
  t: Theme,
  buf: Buffer,
  area: Rect,
  e: Editor,
  language: problem.Language,
  current: Bool,
) -> #(Buffer, Option(Position)) {
  let height = int.max(1, area.size.height)
  let digits = string.length(int.to_string(list.length(e.lines)))
  let gutter = digits + 2
  let width = area.size.width - gutter
  let top = editor.top(e, height)
  let #(before, _) = editor.cut(editor.line(e), e.col)
  let x = width_of(before)
  // Scrolled sideways only as far as the cursor needs.
  let left = int.max(0, x - width + 1)
  let x0 = area.position.x
  let y0 = area.position.y
  let coloured =
    coloured_code(t, language, string.join(e.lines, "\n"))
    |> list.drop(top)
  let buf =
    e.lines
    |> list.drop(top)
    |> list.take(height)
    |> list.index_fold(buf, fn(buf, _row, i) {
      let number = text.pad_left(int.to_string(top + i + 1), digits) <> "  "
      let number_look = case top + i == e.row {
        True -> look(t, theme.Subtle)
        False -> look(t, theme.Dim)
      }
      let buf = print(buf, x0, y0 + i, gutter, number, number_look)
      let runs = list.drop(coloured, i) |> list.first |> result.unwrap([])
      print_runs(buf, x0 + gutter, y0 + i, width, drop_runs(runs, left))
    })
  let cursor = case current && width > 0 {
    True -> Some(geometry.Position(x0 + gutter + x - left, y0 + e.row - top))
    False -> None
  }
  #(buf, cursor)
}

fn prompt_lines(t: Theme, s: Sitting) -> List(Line) {
  let p = s.problem
  let #(level, level_colour) = difficulty(s.ref)
  let tag =
    [level, problem.language_label(p.language), s.ref.subcategory]
    |> list.filter(fn(t) { t != "" })
    |> string.join(" · ")
  let quiz = case p.quiz {
    Some(quiz) ->
      list.flatten([
        [plain(t, "")],
        list.index_map(quiz.choices, fn(choice, i) {
          let letter = string.slice("abcd", i, 1)
          coloured(t, letter <> ")  " <> choice, case s.chosen {
            Some(_) if i == quiz.correct -> theme.Success
            Some(n) if n == i -> theme.Error
            _ -> theme.Text
          })
        }),
      ])
    None -> []
  }
  // The follow-ups taken on a concept's question, after the prompt.
  let follow_ups = case s.concept {
    Some(session) ->
      list.index_map(session.taken, fn(ask, i) {
        [
          plain(t, ""),
          Line(
            "Follow-up " <> int.to_string(i + 1) <> ". " <> ask,
            bold(t, theme.Warning),
          ),
        ]
      })
      |> list.flatten
    None -> []
  }
  list.flatten([
    [
      Line(p.title, bold(t, theme.Text)),
      coloured(t, tag, level_colour),
      plain(t, ""),
    ],
    [plain(t, prompt_text(p))],
    follow_ups,
    quiz,
  ])
}

/// The prompt as text. The tour's lessons carry HTML; the drills don't.
fn prompt_text(p: problem.Problem) -> String {
  case p.prompt_html {
    False -> p.prompt
    True -> strip_tags(p.prompt)
  }
}

fn strip_tags(html: String) -> String {
  case string.split_once(html, "<") {
    Error(Nil) -> html
    Ok(#(before, rest)) ->
      case string.split_once(rest, ">") {
        Ok(#(_, after)) -> before <> strip_tags(after)
        Error(Nil) -> before
      }
  }
}

/// The solution `[` and `]` have reached: its place, how many, and it.
fn shown_solution(s: Sitting) -> Result(#(Int, Int, problem.Solution), Nil) {
  let count = list.length(s.problem.solutions)
  let n = int.clamp(s.solution, 0, int.max(0, count - 1))
  list.drop(s.problem.solutions, n)
  |> list.first
  |> result.map(fn(solution) { #(n, count, solution) })
}

fn code_lines(t: Theme, s: Sitting, marked: Option(Int)) -> List(Line) {
  case s.revealed, shown_solution(s) {
    True, Ok(#(_, _, best)) ->
      list.flatten([
        [Line(best.label, bold(t, theme.Success))],
        case best.complexity {
          "" -> []
          complexity -> [dim(t, complexity)]
        },
        case best.note {
          "" -> []
          note -> [plain(t, ""), coloured(t, note, theme.Subtle)]
        },
        [plain(t, "")],
        numbered(t, s.problem.language, best.code),
      ])
    True, Error(Nil) -> [dim(t, "no reference solution")]
    False, _ ->
      case s.problem.check, s.problem.quiz {
        Some(_), _ -> numbered_marked(t, s.problem.language, s.draft, marked)
        None, Some(_) -> []
        None, None -> [
          plain(t, "Nothing to run here: work it out, then look at the answer."),
        ]
      }
  }
}

fn numbered(t: Theme, language: problem.Language, code: String) -> List(Line) {
  numbered_marked(t, language, code, None)
}

/// Numbered code, with the coach's `▶` in the gutter of the line it named.
fn numbered_marked(
  t: Theme,
  language: problem.Language,
  code: String,
  marked: Option(Int),
) -> List(Line) {
  let rows = coloured_code(t, language, code)
  let width = string.length(int.to_string(list.length(rows)))
  list.index_map(rows, fn(runs, i) {
    let number = text.pad_left(int.to_string(i + 1), width)
    let runs = case marked == Some(i + 1) {
      True -> [
        #(number, bold(t, theme.Warning)),
        #(" ▶", bold(t, theme.Warning)),
        ..runs
      ]
      False -> [#(number <> "  ", look(t, theme.Text)), ..runs]
    }
    Spans(string.concat(list.map(runs, fn(run) { run.0 })), runs)
  })
}

/// The line the coach's reply on screen names, if it is about this code.
fn marked_line(m: Model, s: Sitting) -> Option(Int) {
  case app.coached(m, s), coach.shown(m.coach) {
    True, Some(said) if !said.stale -> said.reply.line
    _, _ -> None
  }
}

/// The coach's strip under the code pane: what it said last (or the one
/// `h` stepped back to), with the line it names, or that it is thinking.
fn coach_strip(buf: Buffer, area: Rect, m: Model, s: Sitting) -> Buffer {
  let t = m.theme
  let x = area.position.x + 1
  let y = area.position.y
  let w = area.size.width - 2
  let c = m.coach
  let buf = fill(buf, area)
  let status = case c.process, coach.thinking(c), c.muted {
    _, True, _ -> spinner(m) <> " thinking…"
    coach.Failed(_, _), _, _ if c.failures >= coach.max_attempts ->
      "stopped · " <> app.coach_key(m, keymap.CoachAsk) <> " tries again"
    coach.Failed(_, _), _, _ -> "restarting…"
    _, _, True -> "muted · " <> app.coach_key(m, keymap.CoachAsk) <> " asks"
    _, _, False -> ""
  }
  let place = case c.said, c.back {
    _, 0 -> ""
    said, back ->
      int.to_string(list.length(said) - back)
      <> "/"
      <> int.to_string(list.length(said))
  }
  // In a concept step: the help level, and whether the daemon is there.
  let #(head, status) = case s.concept {
    Some(session) -> #(
      case app.help_level(session) {
        Some(level) ->
          "◆ coach · help "
          <> int.to_string(level)
          <> case session.nudge {
            0 -> ""
            n if n > 0 -> " (+" <> int.to_string(n) <> ")"
            n -> " (" <> int.to_string(n) <> ")"
          }
        None -> "◆ coach"
      },
      case coachd.is_off(m.coachd), status {
        True, "" -> "coach daemon off"
        True, _ -> status <> " · coach daemon off"
        False, _ -> status
      },
    )
    None -> #("◆ coach", status)
  }
  let buf = print(buf, x, y, w, head, bold(t, theme.Accent))
  let used = width_of(head)
  let right =
    [place, status]
    |> list.filter(fn(part) { part != "" })
    |> string.join(" · ")
  let buf = case right {
    "" -> buf
    _ ->
      print(
        buf,
        x + used + 2,
        y,
        w - used - 2,
        right,
        look(t, case coach.thinking(c) {
          True -> theme.Accent
          False -> theme.Dim
        }),
      )
  }
  let offer = case s.concept {
    Some(app.Session(offer: app.Choosing(..), ..)) -> [
      coloured(
        t,
        spinner(m) <> " thinking of a follow-up… (up to 15 s)",
        theme.Accent,
      ),
    ]
    Some(app.Session(offer: app.Offered(ask:, ..), ..)) -> [
      Line("follow-up · " <> ask, bold(t, theme.Warning)),
    ]
    _ -> []
  }
  let body = case offer, coach.shown(c), c.process {
    [_, ..], _, _ -> offer
    [], shown, process -> coach_body(m, c, s, shown, process)
  }
  let rows = int.max(0, area.size.height - 1)
  // A reply or an offer: the page up, in its colour ("… h more" ends a
  // page with more after it).
  let body = case app.strip_text(m, s), body {
    Some(_), [Line(_, style), ..] ->
      list.map(app.strip_page(m, s, area), Line(_, style))
    _, _ -> body
  }
  // Anything else that doesn't fit ends in an ellipsis rather than
  // mid-word.
  let body = case wrapped(body, w) {
    wrapped if rows > 0 ->
      case list.length(wrapped) > rows {
        False -> wrapped
        True ->
          list.index_map(list.take(wrapped, rows), fn(line, i) {
            case i == rows - 1, line {
              True, Line(text, st) ->
                Line(string.slice(string.trim_end(text), 0, w - 1) <> "…", st)
              _, _ -> line
            }
          })
      }
    wrapped -> wrapped
  }
  lines(buf, geometry.rect_new(x, y + 1, w, rows), body, 0)
}

/// The strip's body: the coach's reply on screen, or what it is doing.
fn coach_body(
  m: Model,
  c: coach.Coach,
  s: Sitting,
  shown: Option(coach.Said),
  process: coach.Process,
) -> List(Line) {
  let t = m.theme
  case shown, process {
    Some(said), _ -> {
      let colour = case said.reply.kind {
        coach.Mistake -> theme.Error
        coach.Fine -> theme.Success
        _ -> theme.Warning
      }
      let line = case said.reply.line, s.term {
        Some(n), _ -> "line " <> int.to_string(n) <> " · "
        None, _ -> ""
      }
      let tail = case said.stale {
        True -> " (about older code)"
        False -> ""
      }
      let colour = case said.stale {
        True -> theme.Dim
        False -> colour
      }
      [Line(line <> said.reply.text <> tail, look(t, colour))]
    }
    None, coach.Failed(_, reason) -> [dim(t, "coach: " <> reason)]
    None, coach.Off -> [dim(t, "the coach is off (GLEAMDRILL_COACH=0)")]
    None, _ ->
      case c.muted {
        True -> []
        False -> {
          let ask = "when asked (" <> app.coach_key(m, keymap.CoachAsk) <> ")"
          // What wakes it, by the help level's band.
          let when = case option.map(c.help, coach.band) {
            None | Some(coach.Full) -> "after a pause, after a run, or " <> ask
            Some(coach.Nudge) -> "after a failing run, or " <> ask
            Some(coach.Quiet) -> "only " <> ask
          }
          [dim(t, "watching: it speaks " <> when)]
        }
      }
  }
}

fn output_lines(m: Model, s: Sitting) -> List(Line) {
  let t = m.theme
  case s.problem.quiz, s.chosen {
    Some(quiz), Some(n) -> [
      case n == quiz.correct {
        True -> Line("✓ correct", bold(t, theme.Success))
        False ->
          Line(
            "✗ the answer is " <> string.slice("abcd", quiz.correct, 1),
            bold(t, theme.Error),
          )
      },
      plain(t, ""),
      plain(t, quiz.explanation),
      dim(t, case quiz.page {
        "" -> ""
        page -> "read: " <> page
      }),
    ]
    Some(quiz), None if s.revealed -> [
      Line(
        "the answer is " <> string.slice("abcd", quiz.correct, 1),
        bold(t, theme.Success),
      ),
      plain(t, ""),
      plain(t, quiz.explanation),
    ]
    Some(_), None -> [dim(t, "no answer yet")]
    None, _ -> {
      // Follow-ups the code met before they were asked, under the summary.
      let met =
        list.filter_map(app.follow_up_outcomes(m), fn(pair) {
          case pair.1 {
            "met_already" ->
              Ok(Line("✓ already: " <> pair.0, bold(t, theme.Success)))
            _ -> Error(Nil)
          }
        })
      case run_lines(m, s.run) {
        [summary, ..rest] -> [summary, ..list.append(met, rest)]
        [] -> met
      }
    }
  }
}

fn run_lines(m: Model, run: web.RunState) -> List(Line) {
  let t = m.theme
  case run {
    web.RunIdle -> [dim(t, "not run yet")]
    web.Running(_, _) -> [coloured(t, spinner(m) <> " running…", theme.Accent)]
    web.Ran(outcome, stdout) -> {
      let printed = case string.trim(stdout) {
        "" -> []
        text -> [plain(t, ""), dim(t, "printed:"), plain(t, text)]
      }
      list.append(outcome_lines(t, outcome), printed)
    }
  }
}

/// The cases with the failing ones first, each group in its own order: a
/// red case shows without scrolling, a follow-up's new ones included.
pub fn failing_first(cases: List(web.CaseResult)) -> List(web.CaseResult) {
  let #(passed, failed) = list.partition(cases, fn(c) { c.passed })
  list.append(failed, passed)
}

fn outcome_lines(t: Theme, outcome: web.RunOutcome) -> List(Line) {
  case outcome {
    web.TimedOut -> [Line("timed out", bold(t, theme.Error))]
    web.Errored(error) -> [
      Line(
        error.phase
          <> " error"
          <> case error.line {
          Some(line) -> " on line " <> int.to_string(line)
          None -> ""
        },
        bold(t, theme.Error),
      ),
      plain(t, error.message),
    ]
    web.Cases(cases) -> {
      let passed = list.count(cases, fn(c) { c.passed })
      let total = list.length(cases)
      [
        case passed == total && total > 0 {
          True ->
            Line(
              "✓ all " <> int.to_string(total) <> " passed",
              bold(t, theme.Success),
            )
          False ->
            Line(
              int.to_string(passed) <> "/" <> int.to_string(total) <> " passed",
              bold(t, theme.Error),
            )
        },
        ..list.flat_map(failing_first(cases), fn(c) {
          case c.passed {
            True -> [coloured(t, "✓ " <> c.label, theme.Success)]
            False -> [
              coloured(t, "✗ " <> c.label, theme.Error),
              dim(t, "    expected " <> c.expected),
              dim(t, "    got      " <> c.actual),
            ]
          }
        })
      ]
    }
  }
}

fn summary(buf: Buffer, area: Rect, m: Model, s: Sitting) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "done"), page_hints(m), True)
  let graded = list.reverse(s.graded)
  let content =
    list.flatten([
      [
        Line(
          "Sitting done: " <> plural(list.length(graded), "drill") <> " graded",
          bold(t, theme.Success),
        ),
        plain(t, ""),
      ],
      list.map(graded, fn(entry) {
        let #(ref, rating, seconds) = entry
        plain(
          t,
          pad(ref.title, 46)
            <> pad(grade_name(rating), 8)
            <> "next in "
            <> format.interval(seconds),
        )
      }),
    ])
  lines(buf, inner, content, 0)
}

/// The list is done and a card is coming back: count down to it.
fn waiting(buf: Buffer, area: Rect, m: Model, s: Sitting) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(t, buf, area, title(m, "waiting"), page_hints(m), True)
  let next = case app.next_back(s, sys.now_ms()) {
    Some(#(ref, ms)) -> [
      Line("Next: " <> ref.title, bold(t, theme.Success)),
      plain(t, "back in " <> countdown(ms)),
    ]
    None -> []
  }
  let later =
    s.returning
    |> list.sort(fn(a, b) { int.compare(a.1, b.1) })
    |> list.drop(1)
    |> list.map(fn(r) { dim(t, "then " <> r.0.title) })
  let content =
    list.flatten([
      next,
      later,
      [
        plain(t, ""),
        dim(
          t,
          plural(list.length(s.graded), "grade")
            <> " so far · the card opens by itself",
        ),
      ],
    ])
  lines(buf, inner, content, 0)
}

/// `4m 05s`, or `12s` under a minute.
fn countdown(ms: Int) -> String {
  let seconds = { ms + 999 } / 1000
  case seconds < 60 {
    True -> int.to_string(seconds) <> "s"
    False ->
      int.to_string(seconds / 60)
      <> "m "
      <> string.pad_start(int.to_string(seconds % 60), 2, "0")
      <> "s"
  }
}

fn grade_name(rating: fsrs.Rating) -> String {
  case rating {
    fsrs.Again -> "again"
    fsrs.Hard -> "hard"
    fsrs.Good -> "good"
    fsrs.Easy -> "easy"
  }
}

// --- overlays -------------------------------------------------------------------

fn popup(
  t: Theme,
  buf: Buffer,
  screen: Rect,
  width: Int,
  height: Int,
  label: String,
  foot: String,
) -> #(Buffer, Rect) {
  let w = int.min(width, screen.size.width - 2)
  let h = int.min(height, screen.size.height - 2)
  let area =
    geometry.rect_new(
      screen.position.x + { screen.size.width - w } / 2,
      screen.position.y + { screen.size.height - h } / 2,
      w,
      h,
    )
  framed(t, fill(buf, area), area, label, foot, True)
}

fn chooser_view(
  buf: Buffer,
  screen: Rect,
  m: Model,
  chooser: app.Chooser,
) -> Buffer {
  let t = m.theme
  let entries = case chooser.sessions {
    True ->
      list.index_map(track.all(), fn(name, i) {
        let attached = case name == m.shared.active_track {
          True -> " (attached)"
          False -> ""
        }
        [
          #(
            int.to_string(i) <> ": " <> track.slug(name) <> attached,
            theme.Text,
          ),
        ]
      })
    False ->
      list.map(app.screens(m), fn(open) {
        let #(number, name, to) = open
        let here = case to == m.screen {
          True -> " (active)"
          False -> ""
        }
        [#(int.to_string(number) <> ": " <> name <> here, theme.Text)]
      })
  }
  let label = case chooser.sessions {
    True -> "choose-tree -s"
    False -> "choose-tree -w"
  }
  let #(buf, inner) =
    popup(
      t,
      buf,
      screen,
      46,
      list.length(entries) + 2,
      label,
      border(m, keymap.ChooserList),
    )
  rows(t, buf, inner, entries, fn(row) { row }, chooser.cursor)
}

/// `?`: the keys, grouped as herdr groups them. What works here first, then
/// what the prefix does. Two columns where there is room.
fn help(buf: Buffer, screen: Rect, m: Model, scroll: Int) -> Buffer {
  let t = m.theme
  let name = keys.tmux_name(m.prefix_key)
  let group = fn(group: keymap.Group) {
    list.flatten([
      [Line(group.title, bold(t, theme.Accent))],
      list.map(group.rows, fn(row) {
        Line(pad(row.label, 10) <> row.help, look(t, theme.Text))
      }),
      [plain(t, "")],
    ])
  }
  // Here, the windows and the tracks down the left; the panes and the rest
  // down the right.
  let #(first, second) =
    list.split(keymap.help(app.hint_context(m), m.prefix_key), 3)
  let left = list.flat_map(first, group)
  let right = list.flat_map(second, group)
  let footer = [
    dim(
      t,
      "tmux and herdr keep C-b. This app's prefix: "
        <> name
        <> " (twice sends it on; GLEAMDRILL_PREFIX sets it).",
    ),
  ]
  let two = screen.size.width >= 96
  let rows = case two {
    True -> int.max(list.length(left), list.length(right))
    False -> list.length(left) + list.length(right)
  }
  let #(buf, inner) =
    popup(
      t,
      buf,
      screen,
      case two {
        True -> 100
        False -> 64
      },
      rows + 3,
      "keys",
      border(m, keymap.HelpOverlay),
    )
  let body = shrink_bottom(inner, 1)
  let buf = case two {
    True -> {
      let assert [l, _, r] =
        geometry.split(Horizontal, body, [Percentage(50), Length(2), Fill])
      let at = int.min(scroll, int.max(0, rows - body.size.height))
      buf |> lines(l, left, at) |> lines(r, right, at)
    }
    False -> {
      let content = list.append(left, right)
      let most =
        int.max(
          0,
          list.length(wrapped(content, body.size.width)) - body.size.height,
        )
      lines(buf, body, content, int.min(scroll, most))
    }
  }
  lines(buf, bottom_row(inner), footer, 0)
}

fn shrink_bottom(area: Rect, rows: Int) -> Rect {
  geometry.rect_new(
    area.position.x,
    area.position.y,
    area.size.width,
    int.max(0, area.size.height - rows),
  )
}

fn bottom_row(area: Rect) -> Rect {
  geometry.rect_new(
    area.position.x,
    area.position.y + int.max(0, area.size.height - 1),
    area.size.width,
    1,
  )
}

fn login_view(
  buf: Buffer,
  screen: Rect,
  m: Model,
  login: app.Login,
) -> #(Buffer, Option(Position)) {
  let t = m.theme
  let #(buf, inner) =
    popup(t, buf, screen, 56, 8, "sign in", border(m, app.context(m)))
  let field = fn(buf, y, label, value, active) {
    let buf = print(buf, inner.position.x, y, 10, label, look(t, theme.Subtle))
    print(
      buf,
      inner.position.x + 10,
      y,
      inner.size.width - 10,
      value,
      case active {
        True -> theme.selected_bold(t, theme.Text)
        False -> look(t, theme.Text)
      },
    )
  }
  let masked = string.repeat("•", string.length(login.password))
  let y = inner.position.y
  let buf = field(buf, y, "email", login.email, !login.on_password)
  let buf = field(buf, y + 1, "password", masked, login.on_password)
  let buf =
    lines(
      buf,
      geometry.rect_new(inner.position.x, y + 3, inner.size.width, 2),
      [
        dim(t, case login.busy {
          True -> "signing in…"
          False -> ""
        }),
        dim(t, "no account yet? sign up on the web"),
      ],
      0,
    )
  let cursor = case login.on_password {
    True ->
      geometry.Position(inner.position.x + 10 + string.length(masked), y + 1)
    False -> geometry.Position(inner.position.x + 10 + width_of(login.email), y)
  }
  #(buf, Some(cursor))
}

// --- the status line --------------------------------------------------------------

/// `[neetcode-150] 0:study* 1:browse- …`, the prefix chip, then the message
/// or the keys that matter here, as the web's status line has them.
fn status_line(
  buf: Buffer,
  area: Rect,
  m: Model,
) -> #(Buffer, Option(Position)) {
  let t = m.theme
  let y = area.position.y
  let x0 = area.position.x
  let width = area.size.width
  let bar = look(t, theme.Text)
  let buf = print(buf, x0, y, width, string.repeat(" ", width), bar)
  case m.prompt {
    Some(text) -> {
      let buf = print(buf, x0, y, width, ":" <> text, look(t, theme.Text))
      #(buf, Some(geometry.Position(x0 + 1 + width_of(text), y)))
    }
    None -> {
      // A phone's line is for the keys; the track is in the window title.
      let #(buf, x) = case width < narrow_width {
        True -> #(buf, x0)
        False -> {
          let session = "[" <> track.slug(m.shared.active_track) <> "]"
          #(
            print(buf, x0, y, width, session, theme.chip(t, theme.Success)),
            x0 + width_of(session) + 1,
          )
        }
      }
      // The prefix comes first, so the numbers after it read as what to
      // press after it. Armed, it says so and the numbers light up.
      let name = keys.tmux_name(m.prefix_key)
      let chip = case m.armed {
        True -> " " <> name <> " … pick "
        False -> " " <> name <> " ▸ "
      }
      let buf =
        print(buf, x, y, x0 + width - x, chip, case m.armed {
          True -> theme.chip(t, theme.Accent)
          False -> look(t, theme.Subtle)
        })
      let x = x + width_of(chip)
      let open = app.screens(m)
      // A phone has room for the current window only.
      let shown = case width < narrow_width {
        True -> list.filter(open, fn(window) { window.2 == m.screen })
        False -> open
      }
      let #(buf, x) =
        list.fold(shown, #(buf, x), fn(acc, window) {
          let #(i, name, to) = window
          let #(buf, x) = acc
          let current = to == m.screen
          let number = int.to_string(i)
          let #(number_look, name_look) = case current, m.armed {
            True, _ -> #(
              theme.chip(t, theme.Accent),
              theme.chip(t, theme.Accent),
            )
            False, True -> #(bold(t, theme.Accent), look(t, theme.Text))
            False, False -> #(look(t, theme.Dim), look(t, theme.Subtle))
          }
          let label = " " <> name <> " "
          let buf = print(buf, x, y, x0 + width - x, " " <> number, number_look)
          let x = x + 1 + width_of(number)
          #(
            print(buf, x, y, x0 + width - x, label, name_look),
            x + width_of(label),
          )
        })
      let x = x + 2
      let #(tail, tail_look) = case m.message {
        Some(text) -> #(text, bold(t, theme.Warning))
        None -> #(footer(m, x0 + width - x), look(t, theme.Dim))
      }
      #(print(buf, x, y, x0 + width - x, tail, tail_look), None)
    }
  }
}

/// What to press next: the keymap's status-line hints for what is on
/// screen. The grades say what each would give where there is room, and
/// shrink to `1-4 grade` where there isn't.
fn footer(m: Model, room: Int) -> String {
  let typing = app.context(m) == keymap.DrillTerminal
  case m.screen, m.sitting {
    Drill, Some(s) if s.grading -> "saving the grade…"
    // The editor runs behind another pane, or another window: say so, as
    // a grade or a skip puts it away with what it last saved.
    Drill, Some(app.Sitting(term: Some(_), ..)) if !typing ->
      noted(m, "editor open · e returns · :w saves", room)
    _, Some(app.Sitting(term: Some(_), ..)) if !typing ->
      noted(m, "editor open on the drill window", room)
    _, _ -> footer_rows(m, room)
  }
}

/// A note, then as many of the hints as fit after it.
fn noted(m: Model, note: String, room: Int) -> String {
  let rest = footer_rows(m, room - width_of(note) - 2)
  clip(note <> "  " <> rest, room)
}

fn footer_rows(m: Model, room: Int) -> String {
  case m.screen, m.sitting {
    _, _ -> {
      let rows =
        keymap.hints(app.hint_context(m), m.prefix_key, keymap.Footer)
        |> coach_hints(m)
        |> follow_up_hints(m)
      let full =
        list.map(rows, fn(row) {
          case grade_of(row), m.sitting {
            Ok(rating), Some(s) ->
              hint(row) <> " " <> format.interval(app.grade_hint(m, s, rating))
            _, _ -> hint(row)
          }
        })
      let #(grades, others) =
        list.partition(rows, fn(row) { result.is_ok(grade_of(row)) })
      let short = case grades, list.last(grades) {
        [first, ..], Ok(last) -> [
          first.label <> "-" <> last.label <> " grade",
          ..list.map(others, hint)
        ]
        _, _ -> list.map(others, hint)
      }
      [full, list.map(rows, hint), short]
      |> list.find(fn(entries) { width_of(string.join(entries, "  ")) <= room })
      |> result.unwrap(short)
      |> fitted(room)
    }
  }
}

fn grade_of(row: keymap.Row) -> Result(fsrs.Rating, Nil) {
  case row.keys {
    [#(_, keymap.Grade(rating)), ..] -> Ok(rating)
    _ -> Error(Nil)
  }
}

/// The entries that fit in `room`, losing whole ones from before the last.
fn fitted(entries: List(String), room: Int) -> String {
  let line = string.join(entries, "  ")
  case width_of(line) <= room, list.reverse(entries) {
    False, [last, _, ..earlier] -> fitted(list.reverse([last, ..earlier]), room)
    _, _ -> line
  }
}
