//// Drawing: each screen, the drill's panes, the overlays and tmux's status
//// line, in the web app's Catppuccin Mocha colours.
////
//// No key is named here. The hints on a panel's bottom border, the status
//// line's and the `?` overlay are all read from `keymap`.

import etui/buffer.{type Buffer}
import etui/geometry.{
  type Position, type Rect, Fill, Horizontal, Length, Percentage,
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
import gleamdrill/content/problems/generated/concepts as catalogue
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
  /// A line of code after its gutter (`width` cells: the line number). It
  /// wraps beside the gutter, so a wrapped line keeps its number and its
  /// continuation rows start under the code, not under the number.
  Gutter(
    gutter: List(#(String, Style)),
    width: Int,
    runs: List(#(String, Style)),
  )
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
    Gutter(gutter, gutter_width, runs) -> {
      let blank = [#(string.repeat(" ", gutter_width), style.default_style())]
      wrapped_runs(runs, int.max(1, width - gutter_width))
      |> list.index_map(fn(row, i) {
        let lead = case i {
          0 -> gutter
          _ -> blank
        }
        let runs = case row {
          Spans(_, runs) -> runs
          Line(text, look) -> [#(text, look)]
          Gutter(_, _, runs) -> runs
        }
        let runs = list.append(lead, runs)
        Spans(string.concat(list.map(runs, fn(run) { run.0 })), runs)
      })
    }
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
  print_rows(buf, area, wrapped(content, area.size.width), offset)
}

/// Rows already wrapped to `area`'s width, from `offset`.
fn print_rows(
  buf: Buffer,
  area: Rect,
  rows: List(Line),
  offset: Int,
) -> Buffer {
  rows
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
      Spans(_, runs) | Gutter(_, _, runs) ->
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

/// The furthest a pane of `content` scrolls in `area`: its last row at the
/// bottom, and no further.
fn most_scroll(content: List(Line), area: Rect) -> Int {
  int.max(0, list.length(wrapped(content, area.size.width)) - area.size.height)
}

/// A pane's content from `offset`, clamped so the last row can reach the
/// bottom and go no further, with a scrollbar on `frame`'s right border
/// when it doesn't all fit.
fn scrolled(
  t: Theme,
  buf: Buffer,
  frame: Rect,
  area: Rect,
  content: List(Line),
  offset: Int,
  active: Bool,
) -> Buffer {
  let rows = wrapped(content, area.size.width)
  let total = list.length(rows)
  let offset =
    int.clamp(offset, min: 0, max: int.max(0, total - area.size.height))
  buf
  |> print_rows(area, rows, offset)
  |> scrollbar(t, frame, total, offset, area.size.height, active)
}

/// A scrollbar on `frame`'s right border: its thumb as long as the share of
/// `total` rows that `visible` shows, as far down as `offset` is. Nothing
/// when everything fits. The thumb is a heavy line, so it reads without
/// colour.
fn scrollbar(
  buf: Buffer,
  t: Theme,
  frame: Rect,
  total: Int,
  offset: Int,
  visible: Int,
  active: Bool,
) -> Buffer {
  let track = frame.size.height - 2
  case total <= visible || track < 2 || frame.size.width < 2 {
    True -> buf
    False -> {
      let thumb = int.clamp(track * visible / total, min: 1, max: track)
      let at = { track - thumb } * offset / int.max(1, total - visible)
      let x = frame.position.x + frame.size.width - 1
      let thumb_look = case active {
        True -> look(t, theme.Accent)
        False -> look(t, theme.Subtle)
      }
      list.repeat(Nil, thumb)
      |> list.index_fold(buf, fn(buf, _, i) {
        print(buf, x, frame.position.y + 1 + at + i, 1, "┃", thumb_look)
      })
    }
  }
}

/// A rounded panel; the area inside it, a column in from each border and a
/// column of padding inside that. The focused one (`active`) is drawn in
/// the accent with its title as a chip; the rest have a dim border and a
/// dim title, so focus shows by the chip as well as the colour. No keys
/// are written on it: they are in the key bar.
///
/// Drawn a row at a time, a string per row.
fn framed(
  t: Theme,
  buf: Buffer,
  area: Rect,
  title: String,
  active: Bool,
) -> #(Buffer, Rect) {
  let x = area.position.x
  let y = area.position.y
  let w = area.size.width
  let h = area.size.height
  case w < 4 || h < 2 {
    True -> #(buf, geometry.rect_new(x, y, 0, 0))
    False -> {
      let edge = case active {
        True -> look(t, theme.Accent)
        False -> look(t, theme.Border)
      }
      let label = case title {
        "" -> ""
        _ -> clip(" " <> title <> " ", w - 4)
      }
      let top =
        "╭─" <> label <> string.repeat("─", w - 3 - width_of(label)) <> "╮"
      let bottom = "╰" <> string.repeat("─", w - 2) <> "╯"
      let buf =
        buf
        |> buffer.set_string(geometry.Position(x, y), top, edge)
        |> buffer.set_string(geometry.Position(x, y + h - 1), bottom, edge)
      let buf = case label {
        "" -> buf
        _ ->
          buffer.set_string(
            buf,
            geometry.Position(x + 2, y),
            label,
            case active {
              True -> theme.chip(t, theme.Accent)
              False -> look(t, theme.Dim)
            },
          )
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
/// its columns, already padded to the width it is given.
fn rows(
  t: Theme,
  buf: Buffer,
  area: Rect,
  items: List(a),
  row: fn(a, Int) -> List(#(String, theme.Token)),
  cursor: Int,
) -> Buffer {
  let height = area.size.height
  let offset = int.max(0, cursor - height + 1)
  items
  |> list.drop(offset)
  |> list.take(height)
  |> list.index_fold(buf, fn(buf, item, i) {
    let columns = row(item, area.size.width - 2)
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

/// A drill in a list: its state, its category, its title and its level.
/// The title takes what the rest leave; narrow, the level and then the
/// category go.
fn ref_row(
  m: Model,
  ref: ProblemRef,
  width: Int,
) -> List(#(String, theme.Token)) {
  let #(state, state_colour) = card_state(m, ref)
  let #(level, level_colour) = difficulty(ref)
  let state_width = case width < 50 {
    True -> 7
    False -> 9
  }
  let level_width = case width >= 60 {
    True -> 7
    False -> 0
  }
  let category_width = case width >= 70 {
    True ->
      int.clamp(
        { width - state_width - level_width } * 30 / 100,
        min: 14,
        max: 28,
      )
    False -> 0
  }
  let title_width = width - state_width - level_width - category_width
  list.flatten([
    [#(pad(state, state_width), state_colour)],
    case category_width {
      0 -> []
      w -> [#(pad(ref.subcategory, w), theme.Dim)]
    },
    [#(pad(ref.title, title_width), theme.Text)],
    case level_width {
      0 -> []
      w -> [#(pad(level, w), level_colour)]
    },
  ])
}

// --- the frame ------------------------------------------------------------------

pub fn draw(m: Model, screen: Rect) -> #(Buffer, Option(Position)) {
  let body = app.body(screen)
  let buf = buffer.buffer_new(screen)
  // A list or a page reads best at a capped width, centred.
  let page = app.centred(body, page_width)
  let #(buf, editor_cursor) = case m.concepts, m.screen {
    // The concepts screen takes the page's place, whichever page it is.
    Some(cursor), _ -> #(concepts_screen(buf, page, m, cursor), None)
    None, Study -> #(study(buf, page, m), None)
    None, Browse -> #(browse(buf, page, m), None)
    None, Queue -> #(queue_window(buf, page, m), None)
    None, Stats -> #(stats(buf, page, m), None)
    None, Tour -> #(tour(buf, page, m), None)
    None, Settings -> #(settings(buf, page, m), None)
    None, Drill -> drill(buf, body, m)
  }
  // An overlay over the editor has the keys, so the cursor goes with them.
  let editor_cursor = case m.chooser, m.help, m.concepts {
    None, None, None -> editor_cursor
    _, _, _ -> None
  }
  let buf = case m.chooser {
    Some(chooser) -> chooser_view(buf, body, m, chooser)
    None -> buf
  }
  let buf = case m.help {
    Some(scroll) -> help(buf, body, m, scroll)
    None -> buf
  }
  let #(buf, login_cursor) = case m.login {
    Some(login) -> login_view(buf, body, m, login)
    None -> #(buf, None)
  }
  let buf = case screen.size.height >= 3 {
    True -> tab_bar(buf, top_row(screen), m)
    False -> buf
  }
  let #(buf, prompt_cursor) = key_bar(buf, bottom_row(screen), m)
  #(buf, prompt_cursor |> option.or(login_cursor) |> option.or(editor_cursor))
}

/// The list screens' width at most.
const page_width = 120

fn top_row(area: Rect) -> Rect {
  geometry.rect_new(area.position.x, area.position.y, area.size.width, 1)
}

// --- the windows ----------------------------------------------------------------

fn prefix_name(m: Model) -> String {
  keys.tmux_name(m.prefix_key)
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

/// The key that does `action` in `ctx`, for a sentence that names it.
fn key(m: Model, ctx: keymap.Context, action: keymap.Action) -> String {
  keymap.key_for(ctx, m.prefix_key, action)
}

/// A screen's panel title. The track is on the tab bar.
fn title(_m: Model, window: String) -> String {
  window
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
  let #(buf, inner) = framed(t, buf, area, title(m, "study"), True)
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
            fn(ref, width) { ref_row(m, ref, width) },
            int.min(m.study_cursor, list.length(refs) - 1),
          )
      }
    }
  }
}

fn browse(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) = framed(t, buf, area, title(m, "browse"), True)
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
    fn(ref, width) { ref_row(m, ref, width) },
    m.browse.cursor,
  )
}

fn queue_window(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let #(buf, inner) = framed(t, buf, area, title(m, "queue"), True)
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
        fn(card: wire.CardState, width) {
          let reps = case width >= 80 {
            True -> 18
            False -> 0
          }
          list.append(ref_row(m, card.problem, width - reps), [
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

/// A title's column in a line of `width` with notes after it: at most
/// `most`, and half the line when that is narrower.
fn title_column(width: Int, most: Int) -> Int {
  int.clamp(width / 2, min: 1, max: most)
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
  let #(buf, inner) = framed(t, buf, area, title(m, "stats"), True)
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
  let #(buf, inner) = framed(t, buf, area, title(m, "tour"), True)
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
  let #(buf, inner) = framed(t, buf, area, "settings", True)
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
        plain(t, track_scheduler_text(m.shared.settings.scheduler)),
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

/// The track's steps, its cap and how a drill is rated.
fn track_scheduler_text(c: fsrs.Config) -> String {
  "learning "
  <> concept.minutes_text(c.learning_steps)
  <> " · relearning "
  <> concept.minutes_text(c.relearning_steps)
  <> " · at most "
  <> plural(c.maximum_interval, "day")
  <> " · rating 0-10"
}

fn concept_scheduler_text(s: concept.Settings) -> String {
  "learning "
  <> concept.minutes_text(s.learning_steps)
  <> " · relearning "
  <> concept.minutes_text(s.relearning_steps)
  <> " · at most "
  <> plural(s.maximum_days, "day")
}

// --- the concepts screen ---------------------------------------------------------

/// The concepts screen: each concept of the group with its score as a bar,
/// its help level, its rated questions, its progress (the daemon's
/// `history`) and when it is due. The one under the cursor is shown in full
/// beside the list from `app.beside_width`, under it below that; on a phone
/// the rows are the title, the bar and the score. Where there is room, the
/// other groups are listed under the group the cursor is in.
fn concepts_screen(buf: Buffer, area: Rect, m: Model, cursor: Int) -> Buffer {
  let t = m.theme
  let width = area.size.width
  let height = area.size.height
  let entries = app.concept_rows(m)
  let selected = list.drop(entries, cursor) |> list.first
  case width < app.phone_width, width < app.beside_width {
    // A phone: one pane, the rows compact, the one chosen in brief under.
    True, _ -> {
      let #(buf, inner) = framed(t, buf, area, "concepts", True)
      let used = concept_list(buf, inner, m, entries, cursor, False)
      let below =
        geometry.rect_new(
          inner.position.x,
          inner.position.y + used.1 + 1,
          inner.size.width,
          int.max(0, inner.size.height - used.1 - 1),
        )
      case selected {
        Ok(#(c, card)) -> lines(used.0, below, concept_brief(m, c, card), 0)
        Error(Nil) -> used.0
      }
    }
    // The list over the one chosen.
    False, True -> {
      let list_height =
        int.min(height, list.length(entries) + concept_head_rows + 2)
      let top =
        geometry.rect_new(area.position.x, area.position.y, width, list_height)
      let #(buf, inner) = framed(t, buf, top, "concepts", True)
      let #(buf, _) = concept_list(buf, inner, m, entries, cursor, False)
      let rest = height - list_height
      case selected, rest >= 4 {
        Ok(#(c, card)), True ->
          concept_detail(
            buf,
            geometry.rect_new(
              area.position.x,
              area.position.y + list_height,
              width,
              rest,
            ),
            m,
            c,
            card,
          )
        _, _ -> buf
      }
    }
    // The list beside the one chosen.
    False, False -> {
      let side = int.clamp(width * 3 / 8, min: 36, max: 52)
      let left =
        geometry.rect_new(
          area.position.x,
          area.position.y,
          width - side,
          height,
        )
      let right =
        geometry.rect_new(
          area.position.x + width - side,
          area.position.y,
          side,
          height,
        )
      let #(buf, inner) = framed(t, buf, left, "concepts", True)
      let #(buf, _) = concept_list(buf, inner, m, entries, cursor, True)
      case selected {
        Ok(#(c, card)) -> concept_detail(buf, right, m, c, card)
        Error(Nil) -> buf
      }
    }
  }
}

/// The rows above a group's concepts: its name, and the columns' labels.
const concept_head_rows = 2

/// What a concept row shows at a width: the title's cells, the score bar's,
/// and each optional column's (0 where it is left out), so the labels line
/// up with the rows. Under 44 cells a row is the title, the bar and the
/// score; then the help level and when it is due; then the rated
/// questions; then the progress.
type Columns {
  Columns(
    title: Int,
    bar: Int,
    score: Int,
    help: Int,
    rated: Int,
    trend: Int,
    due: Int,
  )
}

fn concept_columns(width: Int) -> Columns {
  let compact = width < 44
  let help = case compact {
    True -> 0
    False -> 6
  }
  let due = case compact {
    True -> 0
    False -> 9
  }
  let rated = case width >= 56 {
    True -> 7
    False -> 0
  }
  let trend = case width >= 64 {
    True -> 9
    False -> 0
  }
  let bar = case compact {
    True -> int.clamp(width / 4, min: 6, max: 10)
    False -> int.clamp(width / 7, min: 8, max: 14)
  }
  let score = 6
  let title = int.max(8, width - bar - score - help - rated - trend - due)
  Columns(title:, bar:, score:, help:, rated:, trend:, due:)
}

/// A score as a bar of `width` cells: heavy for the share it has, light for
/// the rest, so it reads without colour; all light with no score.
fn score_bar(score: Option(Float), width: Int) -> List(#(String, theme.Token)) {
  let filled = case score {
    Some(x) -> float.round(float.clamp(x, 0.0, 1.0) *. int.to_float(width))
    None -> 0
  }
  [
    #(string.repeat("━", filled), theme.Accent),
    #(string.repeat("─", width - filled), theme.Dim),
  ]
  |> list.filter(fn(run) { run.0 != "" })
}

/// When a concept is due, by its card: "new" with none.
fn concept_due(card: Option(concept.Card)) -> #(String, theme.Token) {
  case card {
    None -> #("new", theme.Info)
    Some(card) ->
      case fsrs.interval_seconds(card.card, timestamp.system_time()) {
        seconds if seconds <= 0 -> #("due now", theme.Success)
        seconds -> #(concept.due_text(seconds), theme.Subtle)
      }
  }
}

/// The list: the cursor's group, its columns' labels and its concepts;
/// then, when `others` and there is room, each other group under it, its
/// rows dimmed (`s` moves the cursor there). Returns the buffer and the
/// rows used.
fn concept_list(
  buf: Buffer,
  inner: Rect,
  m: Model,
  entries: List(#(catalogue.Concept, Option(concept.Card))),
  cursor: Int,
  others: Bool,
) -> #(Buffer, Int) {
  let t = m.theme
  let x = inner.position.x
  let y = inner.position.y
  let w = inner.size.width
  let all_groups = concept.groups()
  let rest =
    list.filter(all_groups, fn(g) { g != m.concept_group })
    |> list.map(fn(g) {
      #(
        g,
        list.map(concept.in_group(g), fn(c) {
          #(c, concept.card_for(m.guest.concepts, c.id))
        }),
      )
    })
  let needed =
    list.fold(rest, concept_head_rows + list.length(entries), fn(n, group) {
      n + 2 + list.length(group.1)
    })
  let show_others = others && rest != [] && needed <= inner.size.height
  // The group's name, and which of how many with the next when the others
  // aren't shown.
  let place =
    list.index_map(all_groups, fn(g, i) { #(g, i + 1) })
    |> list.key_find(m.concept_group)
    |> result.unwrap(1)
  let next = case show_others, list.length(all_groups) {
    False, n if n > 1 ->
      "  "
      <> int.to_string(place)
      <> "/"
      <> int.to_string(n)
      <> " · next: "
      <> concept.next_group(m.concept_group)
    _, _ -> ""
  }
  let buf = print(buf, x, y, w, m.concept_group, bold(t, theme.Accent))
  let buf =
    print(
      buf,
      x + width_of(m.concept_group),
      y,
      w - width_of(m.concept_group),
      next,
      look(t, theme.Dim),
    )
  let columns = concept_columns(w - 2)
  let buf = concept_labels(buf, x, y + 1, w, t, columns)
  let rows_area =
    geometry.rect_new(
      x,
      y + concept_head_rows,
      w,
      int.min(list.length(entries), inner.size.height - concept_head_rows),
    )
  let buf =
    rows(t, buf, rows_area, entries, concept_row(m, columns, False), cursor)
  let used = concept_head_rows + rows_area.size.height
  case show_others {
    False -> #(buf, used)
    True ->
      list.fold(rest, #(buf, used), fn(acc, group) {
        let #(buf, used) = acc
        let #(name, group_entries) = group
        let top = y + used + 1
        let buf = print(buf, x, top, w, name, bold(t, theme.Subtle))
        let area = geometry.rect_new(x, top + 1, w, list.length(group_entries))
        let buf =
          rows(t, buf, area, group_entries, concept_row(m, columns, True), -1)
        #(buf, used + 2 + list.length(group_entries))
      })
  }
}

/// The columns' labels, dim, over the rows (none on a compact row).
fn concept_labels(
  buf: Buffer,
  x: Int,
  y: Int,
  w: Int,
  t: Theme,
  c: Columns,
) -> Buffer {
  let label = fn(text, width) {
    case width {
      0 -> ""
      _ -> pad(text, width)
    }
  }
  let text =
    "  "
    <> pad("concept", c.title)
    <> pad("score", c.bar + c.score)
    <> label("help", c.help)
    <> label("rated", c.rated)
    <> label("progress", c.trend)
    <> label("due", c.due)
  print(buf, x, y, w, text, look(t, theme.Dim))
}

/// A concept's row: its title, its score as a bar and a percentage, then
/// what the width has room for. `faded`: a group the cursor isn't in.
fn concept_row(
  m: Model,
  c: Columns,
  faded: Bool,
) -> fn(#(catalogue.Concept, Option(concept.Card)), Int) ->
  List(#(String, theme.Token)) {
  fn(entry: #(catalogue.Concept, Option(concept.Card)), _width: Int) {
    let #(item, card) = entry
    let state = app.concept_state(m, item.id)
    let score = option.map(state, fn(s) { s.score })
    let text = case faded {
      True -> theme.Subtle
      False -> theme.Text
    }
    let #(due, due_look) = concept_due(card)
    let cell = fn(width, value, token) {
      case width {
        0 -> []
        _ -> [#(pad(value, width), token)]
      }
    }
    list.flatten([
      [#(pad(item.title, c.title), text)],
      score_bar(score, c.bar - 1),
      [
        #(" ", theme.Text),
        #(
          pad(option.map(score, coachd.percent) |> option.unwrap("—"), c.score),
          case state {
            Some(_) -> theme.Accent
            None -> theme.Dim
          },
        ),
      ],
      cell(
        c.help,
        option.map(state, fn(s) { int.to_string(s.help) })
          |> option.unwrap("—"),
        theme.Subtle,
      ),
      cell(
        c.rated,
        option.map(state, fn(s) { int.to_string(s.questions) })
          |> option.unwrap("—"),
        theme.Subtle,
      ),
      cell(
        c.trend,
        coachd.sparkline(app.concept_history(m, item.id), c.trend - 1),
        theme.Info,
      ),
      cell(c.due, due, due_look),
    ])
  }
}

/// How long ago `ms` (unix ms) was, in a learner's words.
fn ago(ms: Int) -> String {
  let seconds = int.max(0, sys.now_ms() - ms) / 1000
  case seconds {
    _ if seconds < 60 -> "just now"
    _ if seconds < 3600 -> int.to_string(seconds / 60) <> "m ago"
    _ if seconds < 86_400 -> int.to_string(seconds / 3600) <> "h ago"
    _ -> int.to_string(seconds / 86_400) <> "d ago"
  }
}

/// When the concept was last practised: the daemon's last point, else the
/// card's last review; None when never.
fn last_practised(
  m: Model,
  c: catalogue.Concept,
  card: Option(concept.Card),
) -> Option(String) {
  case list.last(app.concept_history(m, c.id)), card {
    Ok(point), _ -> Some(ago(point.at))
    Error(Nil),
      Some(concept.Card(card: fsrs.Card(last_review: Some(at), ..), ..))
    -> {
      let #(seconds, nanos) = timestamp.to_unix_seconds_and_nanoseconds(at)
      Some(ago(seconds * 1000 + nanos / 1_000_000))
    }
    Error(Nil), _ -> None
  }
}

/// "help 6 · 4 rated · due in 30m · 2d ago": a concept in a line.
fn concept_facts(
  m: Model,
  c: catalogue.Concept,
  card: Option(concept.Card),
) -> String {
  let state = app.concept_state(m, c.id)
  let #(due, _) = concept_due(card)
  [
    option.map(state, fn(s) { "help " <> int.to_string(s.help) }),
    option.map(state, fn(s) { int.to_string(s.questions) <> " rated" }),
    Some(case card {
      None -> "new"
      Some(_) -> due
    }),
    option.map(last_practised(m, c, card), fn(when) { "practised " <> when }),
  ]
  |> option.values
  |> string.join(" · ")
}

/// The one chosen, on a phone: what it is about and its facts.
fn concept_brief(
  m: Model,
  c: catalogue.Concept,
  card: Option(concept.Card),
) -> List(Line) {
  let t = m.theme
  list.flatten([
    [coloured(t, concept_facts(m, c, card), theme.Subtle)],
    case app.concept_history(m, c.id) {
      [] -> []
      points -> [
        coloured(t, "progress " <> coachd.sparkline(points, 24), theme.Info),
      ]
    },
    [dim(t, c.summary)],
    case coachd.is_off(m.coachd) {
      True -> [dim(t, "coach daemon off: no scores")]
      False -> []
    },
  ])
}

/// The one chosen, in full: what it is about, its score and help level,
/// its progress, when it was practised and is due, and its last questions.
fn concept_detail(
  buf: Buffer,
  area: Rect,
  m: Model,
  c: catalogue.Concept,
  card: Option(concept.Card),
) -> Buffer {
  let t = m.theme
  let #(buf, inner) = framed(t, buf, area, c.title, False)
  let w = inner.size.width
  let state = app.concept_state(m, c.id)
  let points = app.concept_history(m, c.id)
  let label = fn(text) { #(pad(text, 10), look(t, theme.Dim)) }
  let styled = fn(runs: List(#(String, theme.Token))) {
    list.map(runs, fn(run) { #(run.0, look(t, run.1)) })
  }
  let spans = fn(runs: List(#(String, Style))) {
    Spans(string.concat(list.map(runs, fn(run) { run.0 })), runs)
  }
  let score = option.map(state, fn(s) { s.score })
  let bar_width = int.clamp(w - 16, min: 6, max: 30)
  let #(due, due_look) = concept_due(card)
  let content =
    list.flatten([
      [dim(t, c.summary), plain(t, "")],
      [
        spans([
          label("score"),
          ..styled(
            list.append(score_bar(score, bar_width), [
              #(
                " " <> option.map(score, coachd.percent) |> option.unwrap("—"),
                case state {
                  Some(_) -> theme.Accent
                  None -> theme.Dim
                },
              ),
            ]),
          )
        ]),
      ],
      case state {
        Some(s) -> [
          spans([
            label("help"),
            #(int.to_string(s.help), bold(t, theme.Text)),
            #(" of 10", look(t, theme.Dim)),
          ]),
          spans([
            label("rated"),
            #(plural(s.questions, "question"), look(t, theme.Text)),
            #(" · " <> plural(s.sessions, "session"), look(t, theme.Dim)),
          ]),
        ]
        None -> []
      },
      case points {
        [] -> []
        _ -> [
          spans([
            label("progress"),
            #(coachd.sparkline(points, int.max(4, w - 12)), look(t, theme.Info)),
          ]),
        ]
      },
      [
        spans([
          label("due"),
          #(
            case card {
              None -> "new"
              Some(_) -> due
            },
            look(t, due_look),
          ),
        ]),
      ],
      case last_practised(m, c, card) {
        Some(when) -> [
          spans([label("practised"), #(when, look(t, theme.Text))]),
        ]
        None -> []
      },
      case state {
        Some(coachd.State(recent: [_, ..] as recent, ..)) -> [
          plain(t, ""),
          Line("recent questions", bold(t, theme.Subtle)),
          ..list.flat_map(list.take(recent, 5), recent_lines(t, _))
        ]
        _ -> []
      },
      case coachd.is_off(m.coachd) {
        True -> [
          plain(t, ""),
          dim(t, "coach daemon off: no scores (events kept for its next start)"),
        ]
        False -> []
      },
      [
        plain(t, ""),
        dim(
          t,
          "a session: 3-4 steps, weakest first, each rated 0-10 as it ends",
        ),
      ],
    ])
  lines(buf, inner, content, 0)
}

/// A recent question: passed or not and its step's title, then its
/// rating, the run it passed on and the hints asked; both wrap beside the
/// mark.
fn recent_lines(t: Theme, r: coachd.Recent) -> List(Line) {
  let #(mark, token) = case r.runs_to_pass {
    Some(_) -> #("✓ ", theme.Text)
    None -> #("✗ ", theme.Attention)
  }
  let notes =
    [
      option.map(r.rating, fn(n) { "rated " <> int.to_string(n) }),
      option.map(r.runs_to_pass, fn(n) { "passed on run " <> int.to_string(n) }),
      case r.runs_to_pass {
        None -> Some("not passed")
        Some(_) -> None
      },
      case r.asked_hints {
        0 -> None
        n -> Some(plural(n, "hint"))
      },
    ]
    |> option.values
    |> string.join(" · ")
  [
    Gutter([#(mark, look(t, token))], 2, [
      #(app.step_title(r.stem), look(t, token)),
    ]),
    Gutter([#("  ", look(t, theme.Dim))], 2, [#(notes, look(t, theme.Dim))]),
  ]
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
    Some(app.Sitting(rating: Some(pick), ..) as s) -> #(
      drill_rating(buf, area, m, s, pick),
      None,
    )
    Some(
      app.Sitting(concept: Some(app.Session(asking: True, ..) as session), ..) as s,
    ) -> #(concept_rating(buf, area, m, s, session), None)
    Some(s) -> {
      let up = app.panes(s)
      let layout = app.layout(m, s, area)
      // Talking, the box has the focus: no pane is drawn as current (the
      // output, which would be, is under the box).
      let s = case layout.talk {
        Some(_) -> app.Sitting(..s, pane: OutputPane)
        None -> s
      }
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
      case s.chat, layout.talk {
        Some(chat), _ -> {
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
        // The talk box, where the output and the coach's strip were.
        None, Some(rect) -> {
          let #(buf, _) = drawn
          chat_view(buf, rect, m, s.talk)
        }
        None, None ->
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
  let #(buf, inner) = popup(t, buf, area, 64, 6, "leave " <> session.title)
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

/// A chat with the coach (the check for understanding, or the talk box):
/// what was said, newest at the bottom (scrolled back `chat.scroll` rows),
/// and the line being typed under it.
fn chat_view(
  buf: Buffer,
  area: Rect,
  m: Model,
  chat: app.Chat,
) -> #(Buffer, Option(Position)) {
  let t = m.theme
  let title = case chat.mode {
    app.BeforeCode -> "check for understanding"
    app.Talking -> "talk to the coach"
  }
  let #(buf, inner) = framed(t, fill(buf, area), area, title, True)
  let w = inner.size.width
  let intro = case chat.mode {
    app.BeforeCode -> [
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
    app.Talking -> [
      dim(
        t,
        "Ask about the problem, an idea or an API: the coach sees your code and answers in a few sentences, never with the solution.",
      ),
      plain(t, ""),
    ]
  }
  let said =
    list.map(chat.said, fn(entry) {
      case entry {
        #(True, text) -> Line("you · " <> text, look(t, theme.Text))
        #(False, text) -> Line("coach · " <> text, look(t, theme.Info))
      }
    })
  let waiting = case chat.mode {
    app.BeforeCode -> app.chat_waiting(m)
    app.Talking -> app.talk_waiting(m)
  }
  let status = case waiting, m.coach.process {
    True, _ -> [
      Line(spinner(m) <> " the coach is answering…", look(t, theme.Accent)),
    ]
    False, coach.Failed(_, reason) -> [dim(t, "coach: " <> reason)]
    False, _ -> []
  }
  let room = int.max(0, inner.size.height - 2)
  let body = wrapped(list.flatten([intro, said, status]), w)
  // Newest at the bottom: the intro scrolls away first. Scrolled back, the
  // rows below the window are left out.
  let back = int.clamp(chat.scroll, 0, int.max(0, list.length(body) - room))
  let body = list.take(body, list.length(body) - back)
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
    app.widget_of(chat)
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
      ],
      case app.concept_state(m, session.id) {
        Some(state) -> [
          dim(
            t,
            "now "
              <> coachd.percent(state.score)
              <> " · help "
              <> int.to_string(state.help),
          ),
        ]
        None -> []
      },
      rating_block(
        m,
        session.pick,
        inner.size.width,
        RatingKeys(
          keymap.ConceptRate,
          keymap.ConfirmPick,
          keymap.RateQuestion,
          "",
        ),
      ),
      case session.played {
        [] -> []
        _ -> [
          plain(t, ""),
          dim(t, "earlier in this session:"),
          ..step_lines(t, session, inner.size.width)
        ]
      },
    ])
  lines(buf, inner, content, 0)
}

/// A track's drill is done: how well was it known? The rating is the
/// grade, and what it gives is said beside the pick.
fn drill_rating(
  buf: Buffer,
  area: Rect,
  m: Model,
  s: Sitting,
  pick: Int,
) -> Buffer {
  let t = m.theme
  let #(buf, inner) =
    framed(
      t,
      buf,
      area,
      track.label(m.shared.active_track)
        <> " · drill "
        <> int.to_string(s.index + 1)
        <> "/"
        <> int.to_string(list.length(s.refs)),
      True,
    )
  let passed = web.run_passed(s.run)
  let how =
    [
      case s.run, s.chosen {
        _, Some(_) -> None
        web.Ran(..), None if passed -> Some("passed")
        web.Ran(..), None -> Some("not passed")
        _, None -> None
      },
      case s.peeked {
        True -> Some("solution shown")
        False -> None
      },
    ]
    |> option.values
    |> string.join(" · ")
  let grade = app.grade_of_score(pick)
  let gives =
    grade_name(grade)
    <> ", back in "
    <> format.interval(app.grade_hint(m, s, grade))
  let content =
    list.flatten([
      [
        Line(
          s.problem.title,
          bold(t, case passed {
            True -> theme.Success
            False -> theme.Text
          }),
        ),
      ],
      case how {
        "" -> []
        _ -> [dim(t, how)]
      },
      [
        plain(t, ""),
        Line("How well did you know it?", bold(t, theme.Accent)),
        dim(t, "0-3 again · 4-5 hard · 6-8 good · 9-10 easy"),
      ],
      rating_block(
        m,
        pick,
        inner.size.width,
        RatingKeys(
          keymap.DrillRate,
          keymap.ConfirmDrillPick,
          keymap.RateDrill,
          ": " <> gives,
        ),
      ),
    ])
  lines(buf, inner, content, 0)
}

/// Which keys a 0-10 rating screen names, and what its pick gives.
type RatingKeys {
  RatingKeys(
    ctx: keymap.Context,
    confirm: keymap.Action,
    rate: fn(Int) -> keymap.Action,
    gives: String,
  )
}

/// The 0-10 bar, the anchors with the nearest marked, and the keys: the
/// concept's rating screen and a drill's share it.
fn rating_block(
  m: Model,
  pick: Int,
  width: Int,
  keys: RatingKeys,
) -> List(Line) {
  let t = m.theme
  list.flatten([
    [plain(t, "")],
    rating_picker(t, pick, width),
    [plain(t, "")],
    list.map(rating_anchors, fn(anchor) {
      let #(value, words) = anchor
      let near = nearest_anchor(pick) == value
      let style = case near {
        True -> bold(t, theme.Text)
        False -> look(t, theme.Subtle)
      }
      // The words wrap beside the value, not under it.
      let gutter =
        case near {
          True -> "▶ "
          False -> "  "
        }
        <> pad(int.to_string(value), 4)
      Gutter([#(gutter, style)], width_of(gutter), [#(words, style)])
    }),
    [
      plain(t, ""),
      dim(
        t,
        key(m, keys.ctx, keys.confirm)
          <> " rates it "
          <> int.to_string(pick)
          <> keys.gives
          <> " · "
          <> key(m, keys.ctx, keys.rate(0))
          <> "-"
          <> key(m, keys.ctx, keys.rate(9))
          <> " or "
          <> key(m, keys.ctx, keys.rate(10))
          <> " (10) rate at once",
      ),
    ],
  ])
}

/// The three anchors of the 0-10 rating, in the learner's words.
const rating_anchors = [
  #(0, "I couldn't have solved it."),
  #(5, "I knew the idea but needed help with the code."),
  #(10, "I knew the idea and remembered all of it."),
]

/// The anchor a pick is nearest: 0 to 2 the first, 8 to 10 the last.
fn nearest_anchor(pick: Int) -> Int {
  case pick {
    _ if pick <= 2 -> 0
    _ if pick >= 8 -> 10
    _ -> 5
  }
}

/// The 0-10 bar: a segment per value, solid up to the pick and shaded
/// past it, and the values under it with the pick as a chip, so it reads
/// without colour.
fn rating_picker(t: Theme, pick: Int, width: Int) -> List(Line) {
  let segment = int.clamp(width / 11, min: 3, max: 6)
  let values = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  let bar =
    list.map(values, fn(v) {
      let cells =
        string.repeat(
          case v <= pick {
            True -> "█"
            False -> "░"
          },
          segment - 1,
        )
      [
        #(cells, case v == pick, v < pick {
          True, _ -> bold(t, theme.Accent)
          False, True -> look(t, theme.Accent)
          False, False -> look(t, theme.Dim)
        }),
        #(" ", look(t, theme.Text)),
      ]
    })
    |> list.flatten
  let numbers =
    list.map(values, fn(v) {
      let n = int.to_string(v)
      let left = { segment - 1 - string.length(n) } / 2
      let right = segment - 1 - string.length(n) - left
      [
        #(string.repeat(" ", left), look(t, theme.Text)),
        #(n, case v == pick {
          True -> theme.chip(t, theme.Accent)
          False -> look(t, theme.Dim)
        }),
        #(string.repeat(" ", right + 1), look(t, theme.Text)),
      ]
    })
    |> list.flatten
  let spans = fn(runs: List(#(String, Style))) {
    Spans(string.concat(list.map(runs, fn(run) { run.0 })), runs)
  }
  [spans(bar), spans(numbers)]
}

fn step_lines(t: Theme, session: app.Session, width: Int) -> List(Line) {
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
    coloured(
      t,
      pad(mark <> r.title, title_column(width, 52)) <> notes,
      case r.passed {
        True -> theme.Text
        False -> theme.Attention
      },
    )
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
  let #(buf, inner) = framed(t, buf, area, "concept · " <> session.title, True)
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
      step_lines(t, session, inner.size.width),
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
  let buf = print(buf, x, y, w, "▸ " <> s.problem.title, bold(t, theme.Text))
  let used = width_of("▸ " <> s.problem.title)
  let buf = print(buf, x + used, y, w - used, place, look(t, theme.Dim))
  let used = used + width_of(place)
  case level {
    "" -> buf
    _ -> print(buf, x + used + 2, y, w - used - 2, level, look(t, level_colour))
  }
}

/// `prompt  [code]  output`: which pane is up, on a narrow screen.
fn pane_tabs(
  buf: Buffer,
  area: Rect,
  m: Model,
  s: Sitting,
  up: List(Pane),
) -> Buffer {
  let t = m.theme
  let #(buf, _) =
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
  buf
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
  let #(buf, inner) = framed(t, buf, area, label, s.pane == pane)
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
    _, _, _ -> {
      let #(content, offset) = case pane {
        PromptPane -> #(prompt_lines(t, s), prompt_scroll)
        CodePane -> #(code_lines(t, s, marked_line(m, s)), code_scroll)
        OutputPane -> #(output_lines(m, s), output_scroll)
      }
      #(scrolled(t, buf, area, inner, content, offset, s.pane == pane), None)
    }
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
    let gutter = case marked == Some(i + 1) {
      True -> [#(number <> " ▶", bold(t, theme.Warning))]
      False -> [#(number <> "  ", look(t, theme.Dim))]
    }
    Gutter(gutter, width + 2, runs)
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
    None ->
      case s.learning {
        // A track's drill that counts towards a concept: the concept's
        // help level.
        Some(learning) -> #(
          "◆ coach · help " <> int.to_string(option.unwrap(learning.help, 10)),
          status,
        )
        None -> #("◆ coach", status)
      }
  }
  let right =
    [place, status]
    |> list.filter(fn(part) { part != "" })
    |> string.join(" · ")
  let buf = case coach.flashing(c) {
    // A hint nobody asked for just came: the strip's top edge lights up
    // across its width for a moment, and says so in words too.
    True -> {
      let row =
        [" " <> head, "new hint", right]
        |> list.filter(fn(part) { part != "" })
        |> string.join(" · ")
      print(
        buf,
        area.position.x,
        y,
        area.size.width,
        row <> string.repeat(" ", int.max(0, area.size.width - width_of(row))),
        theme.chip(t, theme.Accent),
      )
    }
    False -> {
      let buf = print(buf, x, y, w, head, bold(t, theme.Accent))
      let used = width_of(head)
      case right {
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
    }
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
        coach.Answer -> theme.Info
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
      let run = case run_lines(m, s.run) {
        [summary, ..rest] -> [summary, ..list.append(met, rest)]
        [] -> met
      }
      list.append(coach_on_top(m, s), run)
    }
  }
}

/// After a failing run, the coach's word goes at the top of the output, above
/// the failing cases, where the eye is (it stays in the strip too): its
/// reply, or that it is thinking about the run. Nothing after a pass, before
/// a run, or with the coach off.
fn coach_on_top(m: Model, s: Sitting) -> List(Line) {
  let t = m.theme
  let failed = case s.run {
    web.Ran(_, _) -> !web.run_passed(s.run)
    _ -> False
  }
  let label = #("◆ coach ", bold(t, theme.Accent))
  case
    failed && app.coached(m, s),
    coach.thinking(m.coach),
    coach.shown(m.coach)
  {
    False, _, _ -> []
    True, True, _ -> [
      Spans("◆ coach " <> spinner(m) <> " thinking…", [
        label,
        #(spinner(m) <> " thinking…", look(t, theme.Accent)),
      ]),
    ]
    True, False, Some(said) if !said.stale -> {
      let colour = case said.reply.kind {
        coach.Mistake -> theme.Error
        coach.Fine -> theme.Success
        coach.Answer -> theme.Info
        _ -> theme.Warning
      }
      let text =
        case said.reply.line {
          Some(n) -> "line " <> int.to_string(n) <> " · "
          None -> ""
        }
        <> said.reply.text
      [
        Spans("◆ coach " <> text, [label, #(text, look(t, colour))]),
      ]
    }
    True, False, _ -> []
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
  let #(buf, inner) = framed(t, buf, area, title(m, "done"), True)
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
          pad(ref.title, title_column(inner.size.width, 46))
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
  let #(buf, inner) = framed(t, buf, area, title(m, "waiting"), True)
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

/// Below this width an overlay has no room to float: it takes the whole
/// body, as a screen of its own.
const popup_min_width = 80

/// An overlay over `body`: centred, at most `width` by `height`, the area
/// under it blanked first; on a narrow terminal, the whole body.
fn popup(
  t: Theme,
  buf: Buffer,
  body: Rect,
  width: Int,
  height: Int,
  label: String,
) -> #(Buffer, Rect) {
  let area = popup_area(body, width, height)
  framed(t, fill(buf, area), area, label, True)
}

/// Where an overlay `width` by `height` goes in `body`.
fn popup_area(body: Rect, width: Int, height: Int) -> Rect {
  case body.size.width < popup_min_width {
    True -> body
    False -> {
      let w = int.min(width, body.size.width - 2)
      let h = int.min(height, body.size.height - 2)
      geometry.rect_new(
        body.position.x + { body.size.width - w } / 2,
        body.position.y + { body.size.height - h } / 2,
        w,
        h,
      )
    }
  }
}

/// Inside a panel's border and its padding, as `framed` leaves it.
fn inside(frame: Rect) -> Rect {
  geometry.rect_new(
    frame.position.x + 2,
    frame.position.y + 1,
    int.max(0, frame.size.width - 4),
    int.max(0, frame.size.height - 2),
  )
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
  let #(buf, inner) = popup(t, buf, screen, 46, list.length(entries) + 2, label)
  rows(t, buf, inner, entries, fn(row, _) { row }, chooser.cursor)
}

/// `?`: the keys, grouped as herdr groups them. What works here first, then
/// what the prefix does. Two columns where there is room.
/// The `?` overlay laid out: where it goes, its two columns (or one), and
/// the line under them.
type HelpPage {
  HelpPage(
    area: Rect,
    two: Bool,
    left: List(Line),
    right: List(Line),
    footer: List(Line),
  )
}

fn help_page(m: Model, screen: Rect) -> HelpPage {
  let t = m.theme
  let name = keys.tmux_name(m.prefix_key)
  let two = screen.size.width >= 96
  // The popup's inner width, and a column's: the help wraps under itself,
  // with the keys standing out to its left.
  let inner_width = case screen.size.width < popup_min_width {
    True -> screen.size.width - 4
    False ->
      int.min(
        case two {
          True -> 100
          False -> 64
        },
        screen.size.width - 2,
      )
      - 4
  }
  let column = case two {
    True -> { inner_width - 2 } / 2
    False -> inner_width
  }
  let group = fn(group: keymap.Group) {
    list.flatten([
      [Line(group.title, bold(t, theme.Accent))],
      list.flat_map(group.rows, fn(row) {
        let said = text.wrap(row.help, int.max(1, column - 10))
        list.index_map(said, fn(part, i) {
          let label = case i {
            0 -> pad(row.label, 10)
            _ -> string.repeat(" ", 10)
          }
          Spans(label <> part, [
            #(label, bold(t, theme.Accent)),
            #(part, look(t, theme.Text)),
          ])
        })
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
  let rows = case two {
    True -> int.max(list.length(left), list.length(right))
    False -> list.length(left) + list.length(right)
  }
  let width = case two {
    True -> 100
    False -> 64
  }
  HelpPage(popup_area(screen, width, rows + 3), two, left, right, footer)
}

/// The keys' part of the overlay: inside its border, less the bottom line.
fn help_body(page: HelpPage) -> Rect {
  shrink_bottom(inside(page.area), 1)
}

/// The furthest the overlay scrolls.
fn help_most(page: HelpPage) -> Int {
  let body = help_body(page)
  case page.two {
    True ->
      int.max(
        0,
        int.max(list.length(page.left), list.length(page.right))
          - body.size.height,
      )
    False -> most_scroll(list.append(page.left, page.right), body)
  }
}

fn help(buf: Buffer, screen: Rect, m: Model, scroll: Int) -> Buffer {
  let t = m.theme
  let page = help_page(m, screen)
  let #(buf, inner) = framed(t, fill(buf, page.area), page.area, "keys", True)
  let body = help_body(page)
  let at = int.min(scroll, help_most(page))
  let buf = case page.two {
    True -> {
      let assert [l, _, r] =
        geometry.split(Horizontal, body, [Percentage(50), Length(2), Fill])
      buf |> lines(l, page.left, at) |> lines(r, page.right, at)
    }
    False -> lines(buf, body, list.append(page.left, page.right), at)
  }
  let total = help_most(page) + body.size.height
  buf
  |> scrollbar(t, page.area, total, at, body.size.height, True)
  |> lines(bottom_row(inner), page.footer, 0)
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
  let #(buf, inner) = popup(t, buf, screen, 56, 8, "sign in")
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

// --- keeping scrolls in range ----------------------------------------------------

/// The model with every scroll in range for a frame `screen`: a pane's and
/// the help's offset at most what puts their last row at the bottom. The
/// view clamps as it draws too; this keeps the stored offset from running
/// on past the end, so scrolling back answers at once. The loop calls it
/// after each key.
pub fn clamp_scroll(m: Model, screen: Rect) -> Model {
  let body = app.body(screen)
  let m = case m.help {
    Some(at) ->
      app.Model(..m, help: Some(int.min(at, help_most(help_page(m, body)))))
    None -> m
  }
  case m.screen, m.sitting {
    Drill, Some(s) if !s.done && !s.waiting -> {
      let t = m.theme
      let panes = app.layout(m, s, body).panes
      let keep = fn(at, pane) {
        case list.key_find(panes, pane) {
          // Not on screen: left as it is.
          Error(Nil) -> at
          Ok(frame) -> {
            let content = case pane {
              PromptPane -> prompt_lines(t, s)
              CodePane -> code_lines(t, s, marked_line(m, s))
              OutputPane -> output_lines(m, s)
            }
            int.min(at, most_scroll(content, inside(frame)))
          }
        }
      }
      let #(prompt, code, output) = s.scroll
      let scroll = #(
        keep(prompt, PromptPane),
        keep(code, CodePane),
        keep(output, OutputPane),
      )
      app.Model(..m, sitting: Some(app.Sitting(..s, scroll:)))
    }
    _, _ -> m
  }
}

// --- the tab bar and the key bar --------------------------------------------------

/// The top row: the screens as tabs, the current one a chip, and the track
/// on the right. While the prefix waits for its next key the tabs' numbers
/// light up and a chip names it, so what to press next is on screen.
/// Narrow, only the current tab keeps its name. The concepts screen, open,
/// is the current tab, after the windows: it has no number, as the windows'
/// numbers are the web app's.
fn tab_bar(buf: Buffer, area: Rect, m: Model) -> Buffer {
  let t = m.theme
  let x0 = area.position.x
  let y = area.position.y
  let width = area.size.width
  let open = app.screens(m)
  let concepts_tab = case m.concepts {
    Some(_) -> " concepts "
    None -> ""
  }
  let current = fn(to: screen.Screen) { to == m.screen && m.concepts == None }
  let named = fn(to: screen.Screen, full: Bool) { full || current(to) }
  // The concepts tab stands a cell apart from the windows.
  let extra = case concepts_tab {
    "" -> 0
    tab -> width_of(tab) + 1
  }
  let tab_width = fn(full: Bool) {
    extra
    + list.fold(open, 0, fn(acc, window) {
      let #(n, name, to) = window
      acc
      + 2
      + width_of(int.to_string(n))
      + case named(to, full) {
        True -> 1 + width_of(name)
        False -> 0
      }
    })
  }
  let chip = case m.armed {
    True -> " " <> prefix_name(m) <> " … "
    False -> ""
  }
  let track_name = " " <> track.slug(m.shared.active_track) <> " "
  let full = tab_width(True) + width_of(chip) + width_of(track_name) <= width
  let with_track =
    tab_width(full) + width_of(chip) + width_of(track_name) <= width
  let #(buf, _) =
    list.fold(open, #(buf, x0), fn(acc, window) {
      let #(buf, x) = acc
      let #(n, name, to) = window
      let number = " " <> int.to_string(n)
      let label = case named(to, full) {
        True -> " " <> name <> " "
        False -> " "
      }
      let #(number_look, label_look) = case current(to), m.armed {
        True, _ -> #(theme.chip(t, theme.Accent), theme.chip(t, theme.Accent))
        False, True -> #(bold(t, theme.Accent), look(t, theme.Text))
        False, False -> #(look(t, theme.Dim), look(t, theme.Subtle))
      }
      let room = x0 + width - x
      let buf = print(buf, x, y, room, number, number_look)
      let x = x + width_of(number)
      #(
        print(buf, x, y, x0 + width - x, label, label_look),
        x + width_of(label),
      )
    })
  let buf = case concepts_tab {
    "" -> buf
    tab -> {
      let at = x0 + tab_width(full) - width_of(tab)
      print(buf, at, y, x0 + width - at, tab, theme.chip(t, theme.Accent))
    }
  }
  let right = x0 + width
  let #(buf, right) = case with_track {
    True -> {
      let at = right - width_of(track_name)
      #(
        print(buf, at, y, width_of(track_name), track_name, look(t, theme.Dim)),
        at,
      )
    }
    False -> #(buf, right)
  }
  case chip {
    "" -> buf
    _ -> {
      let at = int.max(x0, right - width_of(chip))
      print(buf, at, y, right - at, chip, theme.chip(t, theme.Accent))
    }
  }
}

/// One hint in the key bar: the key, what it does, and how much it is
/// wanted when the bar is short of room (higher stays longer).
type Entry {
  Entry(key: String, does: String, rank: Int)
}

/// `? help` is never dropped: it lists everything the bar leaves out.
const keep = 100

/// The bottom row: the keys that work here, each key in the accent and
/// what it does dimmed, as many as fit, losing the least wanted first. A
/// message takes its left end; the command line takes the whole row.
fn key_bar(buf: Buffer, area: Rect, m: Model) -> #(Buffer, Option(Position)) {
  let t = m.theme
  let y = area.position.y
  let x0 = area.position.x
  let width = area.size.width
  case m.prompt {
    Some(text) -> {
      let buf = print(buf, x0, y, width, ":", bold(t, theme.Accent))
      let buf = print(buf, x0 + 1, y, width - 1, text, look(t, theme.Text))
      #(buf, Some(geometry.Position(x0 + 1 + width_of(text), y)))
    }
    None -> {
      let #(lead, lead_look) = case m.message, note(m) {
        Some(text), _ -> #(text, bold(t, theme.Warning))
        None, note -> #(note, look(t, theme.Subtle))
      }
      let buf = print(buf, x0, y, width, lead, lead_look)
      let x = case lead {
        "" -> x0
        _ -> x0 + width_of(lead) + 2
      }
      let room = x0 + width - x
      let #(buf, _) =
        entries(m, room)
        |> list.fold(#(buf, x), fn(acc, entry) {
          let #(buf, x) = acc
          let left = x0 + width - x
          let buf = case entry.key {
            "" -> buf
            k -> print(buf, x, y, left, k, bold(t, theme.Accent))
          }
          let x = case entry.key {
            "" -> x
            k -> x + width_of(k) + 1
          }
          let buf =
            print(buf, x, y, x0 + width - x, entry.does, look(t, theme.Dim))
          #(buf, x + width_of(entry.does) + 2)
        })
      #(buf, None)
    }
  }
}

/// What stands before the keys when the drill's state needs saying.
fn note(m: Model) -> String {
  let typing = app.context(m) == keymap.DrillTerminal
  case m.screen, m.sitting {
    Drill, Some(s) if s.grading -> "saving the grade…"
    // The editor runs behind another pane, or another window: say so, as
    // a grade or a skip puts it away with what it last saved.
    Drill, Some(app.Sitting(term: Some(_), ..)) if !typing ->
      "editor open · e returns · :w saves"
    _, Some(app.Sitting(term: Some(_), ..)) if !typing ->
      "editor open on the drill window"
    _, _ -> ""
  }
}

/// The context whose keys the bar shows: an overlay's or the prefix's when
/// one has the keys, otherwise the page's.
fn bar_context(m: Model) -> keymap.Context {
  let ctx = app.context(m)
  case ctx == app.page_context(m) {
    True -> app.hint_context(m)
    False -> ctx
  }
}

/// The key bar's hints from the keymap: the context's own keys first, in
/// the keymap's order of importance, then the rest, `? help` and the way to
/// quit. Where they don't fit, the least wanted go first; a drill's `rate`
/// stays longest.
fn entries(m: Model, room: Int) -> List(Entry) {
  let ctx = bar_context(m)
  let rows = fn(place) {
    keymap.hints(ctx, m.prefix_key, place)
    |> coach_hints(m)
    |> follow_up_hints(m)
  }
  let own =
    rows(keymap.Border)
    |> list.index_map(fn(row, i) { Entry(row.label, row.hint, 80 - i) })
  let rest =
    rows(keymap.Footer)
    |> list.index_map(fn(row, i) {
      Entry(row.label, row.hint, case row.label, row.keys {
        "?", _ -> keep
        // A drill's way to its rating goes last, as the grades did.
        _, [#(_, keymap.OpenRating), ..] -> 90
        _, _ ->
          case row.hint == "quit" {
            True -> 10
            False -> 50 - i
          }
      })
    })
  dropped(list.append(own, rest), room)
}

fn bar_width(entries: List(Entry)) -> Int {
  list.fold(entries, 0, fn(acc, entry) {
    acc
    + width_of(entry.does)
    + case entry.key {
      "" -> 0
      k -> width_of(k) + 1
    }
  })
  + 2
  * int.max(0, list.length(entries) - 1)
}

/// The entries less the least wanted, one at a time, until they fit (the
/// later of two equally wanted goes first); `? help` stays.
fn dropped(entries: List(Entry), room: Int) -> List(Entry) {
  case bar_width(entries) <= room {
    True -> entries
    False -> {
      let least =
        list.index_fold(entries, #(-1, keep), fn(acc, entry, i) {
          case entry.rank <= acc.1 && entry.rank < keep {
            True -> #(i, entry.rank)
            False -> acc
          }
        })
      case least.0 {
        -1 -> entries
        i ->
          dropped(
            list.append(list.take(entries, i), list.drop(entries, i + 1)),
            room,
          )
      }
    }
  }
}
