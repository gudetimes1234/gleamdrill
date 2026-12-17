//// The app's colours as named roles (tokens), drawn at the depth the
//// terminal has: truecolor (the web app's Catppuccin Mocha), 256 colours,
//// the terminal's own 16, or none at all under `NO_COLOR`.
////
//// No other module names a colour. `view` asks for a token's style here,
//// and a meaning never rests on colour alone: a mark (`✓ ✗ ▶`), a word or
//// the weight says it too, so the no-colour look loses nothing.

import etui/style.{type Color, type Style}
import gleam/list
import gleam/result
import gleam/string
import gleamdrill_tui/sys

/// How many colours the terminal shows.
pub type Depth {
  /// `COLORTERM` is `truecolor` or `24bit`.
  TrueColor
  /// `TERM` ends in `256color`.
  Ansi256
  /// The terminal's own 16, so its theme applies.
  Ansi16
  /// `NO_COLOR` is set: weight and marks only.
  NoColor
}

/// A colour's job. Each has a value at every depth.
pub type Token {
  /// Body text.
  Text
  /// Secondary text that still reads easily: column labels, a subtitle.
  Subtle
  /// Text that steps back: hints' words, line numbers, notes.
  Dim
  /// An unfocused pane's border.
  Border
  /// The row under a list's cursor.
  Surface
  /// The focused pane, the current tab, a key in the key bar.
  Accent
  Success
  Warning
  Error
  /// A link, a new card.
  Info
  /// Wants doing: a card that's due, a question not passed.
  Attention
  // Code, as the web editor colours it.
  Keyword
  Str
  Comment
  Number
  TypeName
  Def
  Builtin
  Operator
  Bracket
}

pub type Theme {
  Theme(depth: Depth)
}

pub fn new(depth: Depth) -> Theme {
  Theme(depth)
}

/// The theme for this terminal, from its environment.
pub fn detect() -> Theme {
  Theme(depth_from(sys.env))
}

/// The depth `env` describes: `NO_COLOR` (set and not empty) first, then
/// `COLORTERM`, then `TERM`.
pub fn depth_from(env: fn(String) -> Result(String, Nil)) -> Depth {
  let get = fn(name) { env(name) |> result.unwrap("") |> string.lowercase }
  let colorterm = get("COLORTERM")
  let term = get("TERM")
  case get("NO_COLOR"), term {
    no_color, _ if no_color != "" -> NoColor
    _, "dumb" -> NoColor
    _, _ ->
      case list.contains(["truecolor", "24bit"], colorterm) {
        True -> TrueColor
        False ->
          case string.contains(term, "256color") {
            True -> Ansi256
            False -> Ansi16
          }
      }
  }
}

// --- the palette ------------------------------------------------------------------

/// A token's colour at the theme's depth. `style.Default` is the terminal's
/// own colour, which is what `NO_COLOR` asks for everywhere.
pub fn colour(t: Theme, token: Token) -> Color {
  case t.depth {
    TrueColor -> truecolor(token)
    Ansi256 -> style.Indexed(ansi256(token))
    Ansi16 -> ansi16(token)
    NoColor -> style.Default
  }
}

/// Catppuccin Mocha, as the web app draws it.
fn truecolor(token: Token) -> Color {
  case token {
    Text -> style.Rgb(0xcd, 0xd6, 0xf4)
    Subtle -> style.Rgb(0xa6, 0xad, 0xc8)
    Dim -> style.Rgb(0x7f, 0x84, 0x9c)
    Border -> style.Rgb(0x45, 0x47, 0x5a)
    Surface -> style.Rgb(0x31, 0x32, 0x44)
    Accent | Keyword -> style.Rgb(0xcb, 0xa6, 0xf7)
    Success | Str -> style.Rgb(0xa6, 0xe3, 0xa1)
    Warning | TypeName -> style.Rgb(0xf9, 0xe2, 0xaf)
    Error | Builtin -> style.Rgb(0xf3, 0x8b, 0xa8)
    Info | Def -> style.Rgb(0x89, 0xb4, 0xfa)
    Attention | Number -> style.Rgb(0xfa, 0xb3, 0x87)
    Comment | Bracket -> style.Rgb(0x93, 0x99, 0xb2)
    Operator -> style.Rgb(0x89, 0xdc, 0xeb)
  }
}

/// The nearest of xterm's 256 to each Mocha colour.
fn ansi256(token: Token) -> Int {
  case token {
    Text -> 189
    Subtle -> 146
    Dim -> 103
    Border -> 239
    Surface -> 236
    Accent | Keyword -> 183
    Success | Str -> 151
    Warning | TypeName -> 223
    Error | Builtin -> 211
    Info | Def -> 111
    Attention | Number -> 216
    Comment | Bracket -> 103
    Operator -> 117
  }
}

/// The terminal's own 16: text in its default colour, so a light theme
/// reads as well as a dark one.
fn ansi16(token: Token) -> Color {
  case token {
    Text | Subtle | Surface | Bracket -> style.Default
    Dim | Border | Comment -> style.Indexed(8)
    Accent | Keyword -> style.Indexed(5)
    Success | Str -> style.Indexed(2)
    Warning | TypeName | Attention -> style.Indexed(3)
    Error | Builtin -> style.Indexed(1)
    Info | Def -> style.Indexed(4)
    Number -> style.Indexed(11)
    Operator -> style.Indexed(6)
  }
}

// --- styles -----------------------------------------------------------------------

/// Without colour, the tokens that step back are drawn faint instead.
fn faint(t: Theme, token: Token) -> style.Modifier {
  case t.depth, token {
    NoColor, Dim | NoColor, Border | NoColor, Comment -> style.dim()
    _, _ -> style.none()
  }
}

/// `token` on the terminal's own background.
pub fn fg(t: Theme, token: Token) -> Style {
  style.new(colour(t, token), style.Default, faint(t, token))
}

pub fn bold(t: Theme, token: Token) -> Style {
  style.new(colour(t, token), style.Default, style.bold())
}

pub fn italic(t: Theme, token: Token) -> Style {
  style.new(
    colour(t, token),
    style.Default,
    style.add(faint(t, token), style.italic()),
  )
}

/// A chip: the token as the background, the terminal's own background as
/// the text. Drawn reversed, so it reads the same without colour.
pub fn chip(t: Theme, token: Token) -> Style {
  style.new(
    colour(t, token),
    style.Default,
    style.add(style.bold(), style.reverse()),
  )
}

/// `token` in the row under a list's cursor. With 16 colours or none, the
/// whole row is reversed instead of tinted.
pub fn selected(t: Theme, token: Token) -> Style {
  case t.depth {
    TrueColor | Ansi256 ->
      style.new(colour(t, token), colour(t, Surface), style.none())
    Ansi16 | NoColor -> style.new(style.Default, style.Default, style.reverse())
  }
}

pub fn selected_bold(t: Theme, token: Token) -> Style {
  selected(t, token) |> style.add_modifier(style.bold())
}

/// What the editor in the code pane is told when it asks the terminal's
/// colours (nvim does, to choose a dark or a light scheme): its text and
/// background as `rgb:rrrr/gggg/bbbb`. A light terminal says so in
/// `COLORFGBG` (`0;15`); otherwise the answer is a dark one, Mocha's.
pub fn terminal_colours() -> #(String, String) {
  // `Error` is a token here, so the result is read without naming it.
  let light =
    sys.env("COLORFGBG")
    |> result.map(fn(value) {
      list.contains(
        ["7", "15"],
        string.split(value, ";") |> list.last |> result.unwrap(""),
      )
    })
    |> result.unwrap(False)
  case light {
    True -> #("4c4c/4f4f/6969", "efef/f1f1/f5f5")
    False -> #("cdcd/d6d6/f4f4", "1e1e/1e1e/2e2e")
  }
}
