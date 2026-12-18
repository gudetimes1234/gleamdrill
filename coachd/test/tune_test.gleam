import coachd/event
import coachd/state
import coachd/store
import coachd/tune
import coachd/understanding.{Params}
import gleam/int
import gleam/list
import gleam/string
import simplifile
import waggle
import waggle/testing

fn ev(n: Int, rest: String) -> String {
  "{\"id\":\"s1-"
  <> int.to_string(n)
  <> "\",\"concept\":\"binary-search\",\"session\":\"s1\",\"at\":"
  <> int.to_string(1_700_000_000_000 + n)
  <> ",\"type\":"
  <> rest
  <> "}"
}

fn finished(n: Int, rating: Int, runs: Int) -> String {
  ev(
    n,
    "\"question_finished\",\"stem\":\"q"
      <> int.to_string(n)
      <> "\",\"rating\":"
      <> int.to_string(rating)
      <> ",\"runs_to_pass\":"
      <> int.to_string(runs),
  )
}

/// A runs folder with one concept's log, written the way the daemon writes.
fn runs_dir(name: String) -> String {
  let dir = testing.temp_dir("tune-" <> name)
  let log = logs(dir)("binary-search")
  [
    ev(1, "\"session_started\",\"r\":1"),
    finished(2, 8, 1),
    finished(3, 8, 1),
    finished(4, 3, 4),
    finished(5, 8, 1),
  ]
  |> list.index_map(fn(event, i) {
    let assert Ok(Nil) =
      waggle.write(
        log,
        waggle.Logged(id: int.to_string(i), at: 0, n: i + 1, event:),
      )
  })
  dir
}

fn logs(dir: String) {
  store.logs(dir, event.legacy())
}

pub fn same_numbers_same_ending_test() {
  let assert Ok([row]) =
    tune.rows(runs_dir("same"), understanding.default_params())
  assert row.concept == "binary-search"
  assert row.questions == 4
  assert row.now == row.candidate
}

pub fn candidate_numbers_change_the_ending_test() {
  let dir = runs_dir("candidate")
  let assert Ok(params) =
    tune.set(understanding.default_params(), "alpha_slow", "0.6")
  let assert Ok(params) = tune.set(params, "help_max_drop", "4")
  assert params
    == Params(
      ..understanding.default_params(),
      alpha_slow: 0.6,
      help_max_drop: 4,
    )
  let assert Ok([row]) = tune.rows(dir, params)
  assert row.now != row.candidate

  let assert Ok(text) =
    tune.run(["--runs-dir", dir, "alpha_slow=0.6", "help_max_drop=4"], "/x")
  assert string.starts_with(
    text,
    "candidate: alpha_slow=0.6 (was 0.3), help_max_drop=4 (was 2)\n\nconcept",
  )
  assert string.contains(text, "binary-search")
  // The logs are only read.
  let assert Ok([_]) = simplifile.read_directory(dir)
}

pub fn bad_arguments_test() {
  let assert Error(why) = tune.run(["alpha=1"], "/x")
  assert string.starts_with(why, "unknown key: alpha")
  let assert Error(why) = tune.run(["slip=lots"], "/x")
  assert string.starts_with(why, "slip needs a number")
  let assert Error(_) = tune.run(["fast_questions=2.5"], "/x")
  // No logs yet: nothing to replay.
  let assert Ok(text) = tune.run(["--runs-dir", "/nonexistent/runs"], "/x")
  assert string.ends_with(text, "no concept logs in /nonexistent/runs")
  assert tune.run(["--help"], "/x") == Ok(tune.usage)
}

pub fn default_params_replay_old_logs_unchanged_test() {
  // The numbers moved into Params: a log folds to the same state through
  // `apply_logged` (the run's) and `apply_logged_with(default_params())`.
  let assert Ok(events) =
    waggle.read(logs(runs_dir("defaults"))("binary-search"))
  let init = state.init("binary-search")
  assert waggle.fold_logged(events, init, state.apply_logged)
    == waggle.fold_logged(
      events,
      init,
      state.apply_logged_with(understanding.default_params()),
    )
}
