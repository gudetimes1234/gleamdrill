//// The editor in the code pane and the drill's layout: keys turned back
//// into a terminal's bytes, the prompt folding away, the output's fixed
//// height, the editor's whole round trip on a real pseudo-terminal, the
//// full-screen fallback without one, and code in colour.

import etui/geometry
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/content/problem
import gleamdrill_tui/app
import gleamdrill_tui/highlight
import gleamdrill_tui/keymap
import gleamdrill_tui/pty
import gleamdrill_tui/store
import gleamdrill_tui/sys
import gleamdrill_tui/term_keys

const prefix = "ctrl+a"

fn fresh() -> app.Model {
  app.new(store.empty_guest(), False, prefix)
}

fn press(m: app.Model, keys: List(String)) -> app.Model {
  list.fold(keys, m, fn(m, key) { app.keypressed(m, key).0 })
}

/// A guest on the Python track, in a sitting of the starter set.
fn sitting() -> app.Model {
  app.open_guest(fresh(), "NeetCode 150") |> press(["s", "enter"])
}

fn the_sitting(m: app.Model) -> app.Sitting {
  let assert Some(s) = m.sitting
  s
}

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "setEnv")
fn set_env(name: String, value: String) -> Nil

@external(javascript, "./gleamdrill_tui_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Promise(Nil)

// --- keys into the terminal -----------------------------------------------------

pub fn characters_go_as_they_are_test() -> Nil {
  assert term_keys.encode("a") == "a"
  assert term_keys.encode("A") == "A"
  assert term_keys.encode(" ") == " "
  assert term_keys.encode("é") == "é"
  assert term_keys.encode("λ") == "λ"
  assert term_keys.encode("?") == "?"
}

pub fn control_keys_are_their_bytes_test() -> Nil {
  assert term_keys.encode("ctrl+a") == "\u{0001}"
  assert term_keys.encode("ctrl+c") == "\u{0003}"
  assert term_keys.encode("ctrl+w") == "\u{0017}"
  assert term_keys.encode("ctrl+z") == "\u{001A}"
  assert term_keys.encode("enter") == "\r"
  assert term_keys.encode("tab") == "\t"
  assert term_keys.encode("backspace") == "\u{007F}"
  assert term_keys.encode("esc") == "\u{001B}"
  assert term_keys.encode("backtab") == "\u{001B}[Z"
  assert term_keys.encode("shift+tab") == "\u{001B}[Z"
}

pub fn alt_is_an_escape_first_test() -> Nil {
  assert term_keys.encode("alt+x") == "\u{001B}x"
  assert term_keys.encode("alt+\r") == "\u{001B}\r"
  assert term_keys.encode("ctrl+alt+b") == "\u{001B}\u{0002}"
}

pub fn the_named_keys_are_xterm_s_test() -> Nil {
  assert term_keys.encode("up") == "\u{001B}[A"
  assert term_keys.encode("down") == "\u{001B}[B"
  assert term_keys.encode("right") == "\u{001B}[C"
  assert term_keys.encode("left") == "\u{001B}[D"
  assert term_keys.encode("home") == "\u{001B}[H"
  assert term_keys.encode("end") == "\u{001B}[F"
  assert term_keys.encode("delete") == "\u{001B}[3~"
  assert term_keys.encode("pageup") == "\u{001B}[5~"
  assert term_keys.encode("pagedown") == "\u{001B}[6~"
  assert term_keys.encode("f1") == "\u{001B}OP"
  assert term_keys.encode("f4") == "\u{001B}OS"
  assert term_keys.encode("f5") == "\u{001B}[15~"
  assert term_keys.encode("f12") == "\u{001B}[24~"
}

pub fn modifiers_go_into_the_sequence_test() -> Nil {
  assert term_keys.encode("ctrl+left") == "\u{001B}[1;5D"
  assert term_keys.encode("shift+up") == "\u{001B}[1;2A"
  assert term_keys.encode("alt+right") == "\u{001B}[1;3C"
  assert term_keys.encode("ctrl+shift+right") == "\u{001B}[1;6C"
  assert term_keys.encode("ctrl+delete") == "\u{001B}[3;5~"
  assert term_keys.encode("shift+f5") == "\u{001B}[15;2~"
  assert term_keys.encode("shift+f1") == "\u{001B}[1;2P"
}

// --- the prompt, folded ---------------------------------------------------------

pub fn p_folds_the_prompt_away_and_back_test() -> Nil {
  let m = press(sitting(), ["p"])
  let s = the_sitting(m)
  assert s.collapsed
  assert app.panes(s) == [app.CodePane, app.OutputPane]
  let s = the_sitting(press(m, ["p"]))
  assert !s.collapsed
  assert app.panes(s) == [app.PromptPane, app.CodePane, app.OutputPane]
}

pub fn the_prefix_folds_it_too_test() -> Nil {
  assert the_sitting(press(sitting(), ["ctrl+a", "P"])).collapsed
  assert keymap.resolve(keymap.Prefixed, prefix, "P") == Ok(keymap.TogglePrompt)
}

pub fn folded_the_panes_skip_the_prompt_test() -> Nil {
  let m = press(sitting(), ["p"])
  // Next pane goes round the code and the output only.
  let m = press(m, ["ctrl+a", "o"])
  assert the_sitting(m).pane == app.OutputPane
  let m = press(m, ["ctrl+a", "o"])
  assert the_sitting(m).pane == app.CodePane
  // Left has nothing to go to.
  let m = press(m, ["ctrl+a", "left"])
  assert the_sitting(m).pane == app.CodePane
  // Nor does the last pane, once that was the prompt.
  let m = press(sitting(), ["ctrl+a", "left", "p", "ctrl+a", ";"])
  assert the_sitting(m).pane != app.PromptPane
}

pub fn folding_the_prompt_with_it_focused_moves_on_test() -> Nil {
  let m = press(sitting(), ["ctrl+a", "left"])
  assert the_sitting(m).pane == app.PromptPane
  // The prompt pane can't take `p`: it is the drill's key there too.
  let s = the_sitting(press(m, ["p"]))
  assert s.collapsed
  assert s.pane == app.CodePane
}

// --- the layout -----------------------------------------------------------------

fn pane_at(layout: app.DrillLayout, pane: app.Pane) -> geometry.Rect {
  let assert Ok(rect) = list.key_find(layout.panes, pane)
  rect
}

pub fn the_output_keeps_a_few_rows_test() -> Nil {
  // Folded, under 120 columns: the code over the output.
  let s = the_sitting(press(sitting(), ["p"]))
  let layout = app.drill_layout(s, geometry.rect_new(0, 0, 100, 39))
  let output = pane_at(layout, app.OutputPane)
  let code = pane_at(layout, app.CodePane)
  assert output.size.height == app.output_rows
  assert code.size.height == 38 - app.output_rows
  // On a taller screen the code gets the extra rows, not the output.
  let tall = app.drill_layout(s, geometry.rect_new(0, 0, 100, 60))
  assert pane_at(tall, app.OutputPane).size.height == app.output_rows
  // On a very short one, the output has half.
  let short = app.drill_layout(s, geometry.rect_new(0, 0, 100, 11))
  assert pane_at(short, app.OutputPane).size.height == 5
}

pub fn wide_the_panes_are_three_columns_test() -> Nil {
  let s = the_sitting(sitting())
  let layout = app.drill_layout(s, geometry.rect_new(0, 0, 140, 39))
  assert layout.panes
    == [
      #(app.PromptPane, geometry.rect_new(0, 0, 39, 39)),
      #(app.CodePane, geometry.rect_new(39, 0, 62, 39)),
      #(app.OutputPane, geometry.rect_new(101, 0, 39, 39)),
    ]
  // Very wide: the drill is capped and centred, the prompt at a reading
  // width.
  let huge = app.drill_layout(s, geometry.rect_new(0, 0, 300, 60))
  let prompt = pane_at(huge, app.PromptPane)
  assert prompt.position.x == { 300 - app.drill_width } / 2
  assert prompt.size.width <= app.prompt_width
  let output = pane_at(huge, app.OutputPane)
  assert output.position.x + output.size.width
    == { 300 - app.drill_width } / 2 + app.drill_width
}

pub fn between_the_code_has_the_right_test() -> Nil {
  let s = the_sitting(sitting())
  let layout = app.drill_layout(s, geometry.rect_new(0, 0, 100, 30))
  assert layout.panes
    == [
      #(app.PromptPane, geometry.rect_new(0, 0, 40, 15)),
      #(app.CodePane, geometry.rect_new(40, 0, 60, 30)),
      #(app.OutputPane, geometry.rect_new(0, 15, 40, 15)),
    ]
}

pub fn narrow_the_prompt_and_output_sit_under_the_code_test() -> Nil {
  let s = the_sitting(sitting())
  let layout = app.drill_layout(s, geometry.rect_new(0, 0, 80, 22))
  assert layout.tabs == None
  assert layout.panes
    == [
      #(app.PromptPane, geometry.rect_new(0, 14, 40, 8)),
      #(app.CodePane, geometry.rect_new(0, 0, 80, 14)),
      #(app.OutputPane, geometry.rect_new(40, 14, 40, 8)),
    ]
}

pub fn folded_the_code_has_the_width_test() -> Nil {
  let s = the_sitting(press(sitting(), ["p"]))
  let layout = app.drill_layout(s, geometry.rect_new(0, 0, 140, 39))
  assert layout.strip == Some(geometry.rect_new(0, 0, 140, 1))
  assert list.map(layout.panes, fn(pair) { pair.0 })
    == [app.CodePane, app.OutputPane]
  let code = pane_at(layout, app.CodePane)
  assert code.position.y == 1
  // Wide, the output is a column beside it.
  assert code.size.width == 140 - pane_at(layout, app.OutputPane).size.width
  let open =
    app.drill_layout(the_sitting(sitting()), geometry.rect_new(0, 0, 140, 39))
  assert open.strip == None
}

pub fn a_phone_and_zoomed_show_one_pane_test() -> Nil {
  let s = the_sitting(sitting())
  let phone = app.drill_layout(s, geometry.rect_new(0, 0, 50, 29))
  assert phone.tabs == Some(geometry.rect_new(0, 0, 50, 1))
  assert phone.panes == [#(app.CodePane, geometry.rect_new(0, 1, 50, 28))]
  let zoomed = the_sitting(press(sitting(), ["ctrl+a", "z"]))
  let layout = app.drill_layout(zoomed, geometry.rect_new(0, 0, 140, 39))
  assert layout.tabs == None
  assert layout.panes == [#(app.CodePane, geometry.rect_new(0, 0, 140, 39))]
  // Folded and on a phone: the strip, then the tabs.
  let both = the_sitting(press(sitting(), ["p"]))
  let layout = app.drill_layout(both, geometry.rect_new(0, 0, 50, 29))
  assert layout.strip == Some(geometry.rect_new(0, 0, 50, 1))
  assert layout.tabs == Some(geometry.rect_new(0, 1, 50, 1))
}

pub fn the_terminal_goes_inside_the_border_test() -> Nil {
  assert app.term_area(geometry.rect_new(56, 0, 84, 30))
    == geometry.rect_new(57, 1, 82, 28)
}

// --- the editor, without a pseudo-terminal --------------------------------------

pub fn without_a_pty_e_takes_the_whole_terminal_test() -> Nil {
  set_env("GLEAMDRILL_NO_PTY", "1")
  set_env("VISUAL", "true")
  assert !pty.available()
  let #(m, effects) = app.keypressed(sitting(), "e")
  set_env("GLEAMDRILL_NO_PTY", "")
  set_env("VISUAL", "")
  // One effect: the suspend that runs the editor on the real terminal.
  assert list.length(effects) == 1
  assert the_sitting(m).term == None
  assert app.context(m) == keymap.DrillCode(has_check: True, revealed: False)
}

// --- the editor in the pane, for real --------------------------------------------

pub fn a_pty_shows_what_the_program_prints_test() -> Promise(Nil) {
  case pty.available() {
    // No native build here: nothing to check.
    False -> promise.resolve(Nil)
    True -> {
      let assert Ok(id) =
        pty.spawn(
          "sh",
          ["-c", "printf hello; sleep 1"],
          cwd: ".",
          cols: 20,
          rows: 4,
          on_exit: fn(_, _) { Nil },
        )
      use _ <- promise.map(sleep(400))
      let snap = pty.snapshot(id)
      pty.kill(id)
      let first =
        list.first(snap.rows)
        |> option.from_result
        |> option.map(fn(runs) {
          string.concat(list.map(runs, fn(run) { run.text }))
        })
      assert option.map(first, string.starts_with(_, "hello")) == Some(True)
      assert list.length(snap.rows) == 4
      assert snap.cursor_x == 5
    }
  }
}

pub fn e_runs_the_editor_in_the_pane_and_keeps_what_it_saved_test() -> Promise(
  Nil,
) {
  case pty.available() {
    False -> promise.resolve(Nil)
    True -> {
      // An "editor" that writes its file and quits, as `:wq` would.
      set_env("VISUAL", "sh -c 'printf edited > \"$0\"'")
      let #(m, _) = app.keypressed(sitting(), "e")
      set_env("VISUAL", "")
      let s = the_sitting(m)
      let assert Some(t) = s.term
      assert s.pane == app.CodePane
      assert app.context(m) == keymap.DrillTerminal
      assert app.live(m)
      use _ <- promise.map(sleep(500))
      // The exit, as the runtime's mailbox would hand it over.
      let #(m, _) = app.received(m, app.TermExited(t.id, 0))
      let s = the_sitting(m)
      assert s.term == None
      assert s.draft == "edited"
      assert !sys.exists(t.dir)
    }
  }
}

pub fn in_the_pane_every_key_but_the_prefix_is_the_editor_s_test() -> Promise(
  Nil,
) {
  case pty.available() {
    False -> promise.resolve(Nil)
    True -> {
      set_env("VISUAL", "sh -c 'sleep 5' ")
      let #(m, _) = app.keypressed(sitting(), "e")
      set_env("VISUAL", "")
      let assert Some(t) = the_sitting(m).term
      // Grades, skips and Ctrl-C go to the editor, not the drill.
      let typed = press(m, ["1", "n", "ctrl+c", "q", "?"])
      assert !typed.quit
      assert typed.help == None
      assert the_sitting(typed).index == the_sitting(m).index
      assert the_sitting(typed).term == Some(t)
      // The prefix still works: the next pane, and the editor keeps running.
      let aside = press(m, ["ctrl+a", "o"])
      assert the_sitting(aside).pane == app.OutputPane
      assert the_sitting(aside).term == Some(t)
      // `e` goes back to it rather than starting another.
      let back = press(aside, ["e"])
      assert the_sitting(back).pane == app.CodePane
      assert the_sitting(back).term == Some(t)
      // A skip puts it away, and the drill moves on.
      let skipped = press(aside, ["n"])
      assert the_sitting(skipped).term == None
      assert the_sitting(skipped).index == the_sitting(m).index + 1
      use _ <- promise.map(sleep(100))
      assert !pty.is_live(t.id)
      assert !sys.exists(t.dir)
    }
  }
}

// --- code in colour -------------------------------------------------------------

fn kinds(
  language: problem.Language,
  code: String,
) -> List(#(String, highlight.Kind)) {
  highlight.lines(language, code)
  |> list.flatten
  |> list.filter(fn(run) { string.trim(run.0) != "" })
}

pub fn typescript_is_coloured_test() -> Nil {
  let runs =
    kinds(problem.TypeScript, "// note\nconst greeting: string = \"hi\";")
  assert list.contains(runs, #("// note", highlight.Comment))
  assert list.contains(runs, #("const", highlight.Keyword))
  assert list.contains(runs, #("\"hi\"", highlight.Str))
}

pub fn gleam_is_coloured_test() -> Nil {
  let runs = kinds(problem.Gleam, "// note\npub fn main() {\n  \"hi\"\n}")
  assert list.contains(runs, #("// note", highlight.Comment))
  assert list.contains(runs, #("pub", highlight.Keyword))
  assert list.contains(runs, #("fn", highlight.Keyword))
  assert list.contains(runs, #("\"hi\"", highlight.Str))
}

pub fn a_block_comment_carries_across_lines_test() -> Nil {
  let lines = highlight.lines(problem.TypeScript, "/* one\ntwo */ let x = 1")
  assert list.length(lines) == 2
  let assert [_, second] = lines
  assert list.contains(second, #("two */", highlight.Comment))
}

pub fn every_character_is_in_a_run_test() -> Nil {
  let code = "def f(x):\n\treturn x + 1  # one\n\n"
  let lines = highlight.lines(problem.Python, code)
  let joined =
    list.map(lines, fn(runs) { string.concat(list.map(runs, fn(r) { r.0 })) })
    |> string.join("\n")
  assert joined == code
}

pub fn a_language_without_a_tokenizer_is_plain_test() -> Nil {
  let lines = highlight.lines(problem.Concept, "if x then \"y\"")
  assert lines == [[#("if x then \"y\"", highlight.Plain)]]
}
