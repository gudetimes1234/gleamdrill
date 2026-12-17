//// The colour depth read from the environment, and what each depth draws.

import etui/style
import gleam/list
import gleamdrill_tui/theme

fn env(pairs: List(#(String, String))) -> fn(String) -> Result(String, Nil) {
  fn(name) { list.key_find(pairs, name) }
}

pub fn depth_from_the_environment_test() -> Nil {
  assert theme.depth_from(env([#("COLORTERM", "truecolor")])) == theme.TrueColor
  assert theme.depth_from(env([#("COLORTERM", "24bit"), #("TERM", "xterm")]))
    == theme.TrueColor
  assert theme.depth_from(env([#("TERM", "xterm-256color")])) == theme.Ansi256
  assert theme.depth_from(env([#("TERM", "tmux-256color")])) == theme.Ansi256
  assert theme.depth_from(env([#("TERM", "xterm")])) == theme.Ansi16
  assert theme.depth_from(env([])) == theme.Ansi16
  assert theme.depth_from(env([#("TERM", "dumb")])) == theme.NoColor
}

pub fn no_color_wins_test() -> Nil {
  assert theme.depth_from(
      env([
        #("NO_COLOR", "1"),
        #("COLORTERM", "truecolor"),
        #("TERM", "xterm-256color"),
      ]),
    )
    == theme.NoColor
  // Set but empty is not set, as no-color.org says.
  assert theme.depth_from(env([#("NO_COLOR", ""), #("TERM", "xterm-256color")]))
    == theme.Ansi256
}

pub fn no_colour_means_no_colour_test() -> Nil {
  let t = theme.new(theme.NoColor)
  let tokens = [
    theme.Text,
    theme.Accent,
    theme.Success,
    theme.Error,
    theme.Keyword,
    theme.Surface,
  ]
  list.each(tokens, fn(token) {
    assert theme.colour(t, token) == style.Default
    let s = theme.fg(t, token)
    assert s.fg == style.Default && s.bg == style.Default
  })
  // What steps back is faint, a chip and a selection are reversed.
  assert style.has(theme.fg(t, theme.Dim).modifier, style.dim())
  assert style.has(theme.chip(t, theme.Accent).modifier, style.reverse())
  assert style.has(theme.selected(t, theme.Text).modifier, style.reverse())
}

pub fn sixteen_colours_use_the_terminals_own_test() -> Nil {
  let t = theme.new(theme.Ansi16)
  assert theme.colour(t, theme.Text) == style.Default
  assert theme.colour(t, theme.Accent) == style.Indexed(5)
  assert theme.colour(t, theme.Error) == style.Indexed(1)
  assert theme.colour(t, theme.Dim) == style.Indexed(8)
}
