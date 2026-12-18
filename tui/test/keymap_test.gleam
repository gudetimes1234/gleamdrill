//// The keymap as a table: no key means two things in one context, every
//// row's keys do what the row says, text fields type their keys, and each
//// state of the model lands in the context it should.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleamdrill/model as web
import gleamdrill/ui/tmux/command
import gleamdrill/ui/tmux/windows
import gleamdrill_tui/app
import gleamdrill_tui/keymap
import gleamdrill_tui/screen
import gleamdrill_tui/store

const prefix = "ctrl+a"

// --- the table ----------------------------------------------------------------------

pub fn no_key_is_bound_twice_in_a_context_test() -> Nil {
  use ctx <- list.each(keymap.all())
  let bound =
    keymap.rows(ctx, prefix)
    |> list.flat_map(fn(row) { row.keys })
    |> list.map(fn(pair) { pair.0 })
  assert list.unique(bound) == bound
}

pub fn every_key_of_a_row_does_what_the_row_says_test() -> Nil {
  use ctx <- list.each(keymap.all())
  use row <- list.each(keymap.rows(ctx, prefix))
  use pair <- list.each(row.keys)
  assert keymap.resolve(ctx, prefix, pair.0) == Ok(pair.1)
}

pub fn every_hint_is_also_in_the_help_or_names_no_key_test() -> Nil {
  use ctx <- list.each(keymap.all())
  use place <- list.each([keymap.Footer, keymap.Border])
  use row <- list.each(keymap.hints(ctx, prefix, place))
  // `? help` is the one hint the overlay leaves out: it is the overlay.
  assert row.help != "" || row.keys == [] || row.label == "?"
}

pub fn the_help_lists_this_context_first_test() -> Nil {
  let assert [here, ..rest] = keymap.help(keymap.StudyList, prefix)
  assert here.title == "here · study"
  assert list.any(here.rows, fn(row) { row.label == "↵" })
  // Then what the prefix does, in five groups.
  assert list.map(rest, fn(group) { group.title })
    == [
      "windows · C-a then",
      "tracks · C-a then",
      "panes · C-a then",
      "coach · C-a then",
      "more · C-a then",
    ]
  // Nothing is listed without words to go with it.
  use group <- list.each([here, ..rest])
  use row <- list.each(group.rows)
  assert row.label != "" && row.help != ""
}

pub fn a_sentence_can_name_a_key_test() -> Nil {
  assert keymap.key_for(keymap.StudyList, prefix, keymap.StartSitting) == "↵"
  assert keymap.key_for(keymap.BrowseList, prefix, keymap.AddAll) == "A"
  assert keymap.key_for(
      keymap.Prefixed,
      prefix,
      keymap.Run(command.ChooseSession),
    )
    == "s"
  // A key that does nothing here has no name.
  assert keymap.key_for(keymap.StatsPage, prefix, keymap.StartSitting) == ""
}

// --- digits -------------------------------------------------------------------------

pub fn a_digit_says_where_windows_are_and_rates_a_drill_test() -> Nil {
  use n <- list.each([1, 2, 3, 4])
  let key = int.to_string(n)
  // No 1-4 grades in a drill any more: the 0-10 rating is the grade.
  assert keymap.resolve(keymap.DrillCode(True, False), prefix, key)
    == Error(Nil)
  assert keymap.resolve(keymap.DrillQuiz, prefix, key) == Error(Nil)
  assert keymap.resolve(keymap.DrillRate, prefix, key)
    == Ok(keymap.RateDrill(n))
  use ctx <- list.each([
    keymap.StudyList,
    keymap.BrowseList,
    keymap.QueueList,
    keymap.StatsPage,
    keymap.TourPage,
    keymap.SettingsPage(False),
  ])
  assert keymap.resolve(ctx, prefix, key) == Ok(keymap.WindowHint(n))
}

pub fn a_drill_is_rated_0_to_10_with_the_concept_picker_test() -> Nil {
  use ctx <- list.each([keymap.DrillCode(True, False), keymap.DrillQuiz])
  assert keymap.resolve(ctx, prefix, "enter") == Ok(keymap.OpenRating)
  // The bar says `rate 0-10`, never the old grades.
  let labels =
    list.map(keymap.hints(ctx, prefix, keymap.Footer), fn(row) {
      row.label <> " " <> row.hint
    })
  assert list.contains(labels, "↵ rate 0-10")
  assert !list.any(labels, fn(l) { string.contains(l, "again") })
  // The picker's rows are the concept's, with its own way out.
  assert list.map(
      keymap.hints(keymap.DrillRate, prefix, keymap.Footer),
      fn(row) { row.label },
    )
    == ["←/→", "↵", "0-9 t", "esc", "?", "C-a d"]
  assert keymap.resolve(keymap.DrillRate, prefix, "t")
    == Ok(keymap.RateDrill(10))
  assert keymap.resolve(keymap.DrillRate, prefix, "0")
    == Ok(keymap.RateDrill(0))
  assert keymap.resolve(keymap.DrillRate, prefix, "left")
    == Ok(keymap.MoveDrillPick(-1))
  assert keymap.resolve(keymap.DrillRate, prefix, "l")
    == Ok(keymap.MoveDrillPick(1))
  assert keymap.resolve(keymap.DrillRate, prefix, "enter")
    == Ok(keymap.ConfirmDrillPick)
  assert keymap.resolve(keymap.DrillRate, prefix, "esc")
    == Ok(keymap.CloseRating)
}

pub fn a_question_is_rated_0_to_10_and_steps_are_not_graded_test() -> Nil {
  assert keymap.resolve(keymap.ConceptRate, prefix, "3")
    == Ok(keymap.RateQuestion(3))
  assert keymap.resolve(keymap.ConceptRate, prefix, "0")
    == Ok(keymap.RateQuestion(0))
  assert keymap.resolve(keymap.ConceptRate, prefix, "t")
    == Ok(keymap.RateQuestion(10))
  // The footer says it in one entry.
  assert list.map(
      keymap.hints(keymap.ConceptRate, prefix, keymap.Footer),
      fn(row) { row.label },
    )
    == ["←/→", "↵", "0-9 t", "esc", "?", "C-a d"]
  assert keymap.resolve(keymap.ConceptRate, prefix, "esc")
    == Ok(keymap.SkipRating)
  // The bar picker: left and right (h and l) move it, enter rates by it.
  assert keymap.resolve(keymap.ConceptRate, prefix, "left")
    == Ok(keymap.MovePick(-1))
  assert keymap.resolve(keymap.ConceptRate, prefix, "h")
    == Ok(keymap.MovePick(-1))
  assert keymap.resolve(keymap.ConceptRate, prefix, "right")
    == Ok(keymap.MovePick(1))
  assert keymap.resolve(keymap.ConceptRate, prefix, "l")
    == Ok(keymap.MovePick(1))
  assert keymap.resolve(keymap.ConceptRate, prefix, "enter")
    == Ok(keymap.ConfirmPick)
  assert keymap.resolve(keymap.DrillStep(False), prefix, "3") == Error(Nil)
  // + and - nudge the help level, on the step and through the prefix.
  assert keymap.resolve(keymap.DrillStep(False), prefix, "+")
    == Ok(keymap.NudgeHelp(1))
  assert keymap.resolve(keymap.DrillStep(False), prefix, "-")
    == Ok(keymap.NudgeHelp(-1))
  assert keymap.resolve(keymap.Prefixed, prefix, "+") == Ok(keymap.NudgeHelp(1))
  assert keymap.resolve(keymap.Prefixed, prefix, "-")
    == Ok(keymap.NudgeHelp(-1))
  assert keymap.resolve(keymap.DrillStep(False), prefix, "n")
    == Ok(keymap.NextStep)
  assert keymap.resolve(keymap.StudyList, prefix, "c")
    == Ok(keymap.OpenConcepts)
}

pub fn the_prefix_table_is_the_web_s_test() -> Nil {
  assert keymap.resolve(keymap.Prefixed, prefix, "2")
    == Ok(keymap.Run(command.SelectWindow(command.Index(2))))
  assert keymap.resolve(keymap.Prefixed, prefix, "left")
    == Ok(keymap.Run(command.SelectPane(command.Toward(command.Left))))
  assert keymap.resolve(keymap.Prefixed, prefix, "ctrl+b")
    == Ok(keymap.Run(command.SendPrefix))
  // The prefix itself passes on, whichever key it is.
  assert keymap.resolve(keymap.Prefixed, prefix, prefix)
    == Ok(keymap.PassPrefix)
  assert keymap.resolve(keymap.Prefixed, "ctrl+b", "ctrl+b")
    == Ok(keymap.PassPrefix)
}

// --- text fields --------------------------------------------------------------------

pub fn a_text_field_types_the_keys_screens_use_test() -> Nil {
  use ctx <- list.each([
    keymap.Prompt,
    keymap.LoginForm,
    keymap.BrowseFilter,
    keymap.DrillEditor,
    keymap.DrillChat,
    keymap.DrillTalk,
  ])
  assert keymap.fallback(ctx) == keymap.TypeText
  use key <- list.each(["?", "q", "1", "a", "j", "s", "n"])
  assert keymap.resolve(ctx, prefix, key) == Error(Nil)
}

// --- the model's contexts -----------------------------------------------------------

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

/// A study sitting of one queued drill.
fn studying_one() -> app.Model {
  app.open_guest(fresh(), "NeetCode 150")
  |> press(["ctrl+a", "1", "a", "ctrl+a", "0", "enter"])
}

pub fn each_screen_has_its_context_test() -> Nil {
  let m = fresh()
  assert app.context(m) == keymap.StudyList
  assert app.context(press(m, ["ctrl+a", "1"])) == keymap.BrowseList
  assert app.context(press(m, ["ctrl+a", "1", "/"])) == keymap.BrowseFilter
  assert app.context(press(m, ["ctrl+a", "2"])) == keymap.QueueList
  assert app.context(press(m, ["ctrl+a", "4"])) == keymap.TourPage
  assert app.context(press(m, ["ctrl+a", "5"])) == keymap.SettingsPage(False)
}

pub fn an_overlay_takes_the_keys_from_the_page_test() -> Nil {
  let m = fresh()
  assert app.context(press(m, ["ctrl+a"])) == keymap.Prefixed
  assert app.context(press(m, ["ctrl+a", ":"])) == keymap.Prompt
  assert app.context(press(m, ["?"])) == keymap.HelpOverlay
  assert app.context(press(m, ["ctrl+a", "w"])) == keymap.ChooserList
  let login = press(m, ["ctrl+a", "5", "l"])
  assert app.context(login) == keymap.LoginForm
  // The page underneath is still what it was.
  assert app.page_context(login) == keymap.SettingsPage(False)
}

pub fn each_state_of_a_drill_has_its_context_test() -> Nil {
  let m = sitting()
  assert app.context(m) == keymap.DrillCode(has_check: True, revealed: False)
  assert app.context(press(m, ["s"]))
    == keymap.DrillCode(has_check: True, revealed: True)
  assert app.context(press(m, ["E"])) == keymap.DrillEditor
  assert app.context(press(m, ["E", "ctrl+s"]))
    == keymap.DrillSolutionOverEditor(has_check: True)
  assert app.context(press(m, ["ctrl+a", "q"])) == keymap.DrillNumbered
  assert app.context(press(studying_one(), ["enter", "t"])) == keymap.DrillDone
  assert app.context(press(studying_one(), ["enter", "0"]))
    == keymap.DrillWaiting
  assert app.context(press(studying_one(), ["enter"])) == keymap.DrillRate
}

pub fn an_editor_left_open_hints_at_the_drill_s_keys_test() -> Nil {
  let m = press(sitting(), ["E", "ctrl+a", "o"])
  assert app.context(m) == keymap.DrillEditorAside
  assert app.hint_context(m)
    == keymap.DrillCode(has_check: True, revealed: False)
}

// --- keys through the model ---------------------------------------------------------

pub fn the_filter_types_what_the_list_would_act_on_test() -> Nil {
  let m = press(fresh(), ["ctrl+a", "1", "/", "q", "1", "?", "a"])
  assert m.browse.filter == "q1?a"
  assert m.browse.typing
  assert !m.quit
  assert m.help == None
  assert m.screen == screen.Browse
}

pub fn ctrl_c_quits_from_anywhere_test() -> Nil {
  let m = fresh()
  assert press(m, ["ctrl+c"]).quit
  assert press(m, ["ctrl+a", ":", "ctrl+c"]).quit
  assert press(m, ["ctrl+a", "ctrl+c"]).quit
  assert press(m, ["?", "ctrl+c"]).quit
  assert press(sitting(), ["E", "ctrl+c"]).quit
}

pub fn the_numbered_panes_take_one_digit_test() -> Nil {
  let m = press(sitting(), ["ctrl+a", "q", "0"])
  let assert Some(s) = m.sitting
  assert s.pane == app.PromptPane
  assert !s.numbered
  // Any other key takes the numbers off and does nothing else.
  let m = press(sitting(), ["ctrl+a", "q", "n"])
  let assert Some(after) = m.sitting
  let assert Some(before) = sitting().sitting
  assert !after.numbered
  assert after.index == before.index
}

pub fn a_key_the_prefix_lacks_is_the_page_s_test() -> Nil {
  let m = app.open_guest(fresh(), "NeetCode 150") |> press(["s"])
  assert press(m, ["ctrl+a", "j"]).study_cursor == 1
  assert !press(m, ["ctrl+a", "j"]).armed
}

// --- screens ------------------------------------------------------------------------

pub fn every_window_of_the_web_s_is_a_screen_test() -> Nil {
  let open = windows.all(web.Model(..web.default(), route: web.DrillRoute))
  assert list.length(open) == 7
  use window <- list.each(open)
  let assert Ok(_) = screen.of_route(window.route)
}

pub fn the_status_line_s_windows_are_the_web_s_test() -> Nil {
  let names = fn(m) { list.map(app.screens(m), fn(open) { open.1 }) }
  assert names(fresh())
    == ["study", "browse", "queue", "stats", "tour", "settings"]
  // The drill is a window only while a sitting is up.
  assert string.join(names(sitting()), " ")
    == "study browse queue stats tour settings drill"
  assert app.window_keys(sitting(), screen.Drill) == "C-a 6"
}

// --- the ways out ---------------------------------------------------------------------

pub fn every_screen_says_how_to_quit_test() -> Nil {
  use ctx <- list.each(keymap.all())
  let footer =
    keymap.hints(ctx, prefix, keymap.Footer) |> list.map(fn(row) { row.label })
  case ctx {
    keymap.Prompt | keymap.Prefixed -> Nil
    _ -> {
      // Last, so it is the one a narrow status line keeps.
      assert list.last(footer) == Ok("C-a d")
      Nil
    }
  }
  // And the prefix's d quits, whatever the context.
  assert keymap.resolve(keymap.Prefixed, prefix, "d")
    == Ok(keymap.Run(command.DetachClient))
}

pub fn q_quits_from_every_page_test() -> Nil {
  use ctx <- list.each([
    keymap.StudyList,
    keymap.BrowseList,
    keymap.QueueList,
    keymap.StatsPage,
    keymap.TourPage,
    keymap.SettingsPage(False),
    keymap.SettingsPage(True),
  ])
  assert keymap.resolve(ctx, prefix, "q") == Ok(keymap.Quit)
}

pub fn a_concept_step_s_esc_asks_to_leave_test() -> Nil {
  assert keymap.resolve(keymap.DrillStep(False), prefix, "esc")
    == Ok(keymap.LeaveSession)
  assert list.any(
    keymap.hints(keymap.DrillStep(False), prefix, keymap.Footer),
    fn(row) { row.label == "esc" && row.hint == "leave session" },
  )
  assert keymap.resolve(keymap.ConceptLeave, prefix, "enter")
    == Ok(keymap.EndSession)
  assert keymap.resolve(keymap.ConceptLeave, prefix, "esc")
    == Ok(keymap.KeepSession)
  // In the editor's pane the prefix arms, and d then quits.
  assert keymap.resolve(keymap.DrillTerminal, prefix, prefix) == Ok(keymap.Arm)
}
