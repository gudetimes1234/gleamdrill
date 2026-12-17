import coachd/index.{Row}
import coachd/memory
import gleam/bit_array
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import simplifile
import waggle/disk

fn temp_dir(name: String) -> String {
  let dir =
    "build/test-tmp/"
    <> name
    <> "-"
    <> int.to_string(system_time())
    <> "-"
    <> int.to_string(unique())
  let _ = simplifile.delete_all([dir])
  dir
}

/// A fake calendar: day n is the n-th day after the epoch, in ms.
fn day(ms: Int) -> String {
  "day " <> int.to_string(ms / 86_400_000)
}

const day_ms = 86_400_000

pub fn render_test() {
  let rows = [
    Row("trees", 0.5, 5, 2, Some(3 * day_ms), None),
    Row("linked-list", 0.66, 6, 2, Some(9 * day_ms), Some(20 * day_ms)),
    Row("binary-search", 0.771, 4, 3, Some(10 * day_ms), Some(12 * day_ms)),
    Row("a|b", 0.0, 10, 0, None, None),
    Row("graphs", 0.44, 8, 1, Some(1 * day_ms), Some(20 * day_ms)),
  ]
  assert index.render(rows, day) == "# Concepts

<!-- Written by coachd from its event logs whenever a concept changes. Sorted by next due. Each concept has its own page beside this one. -->

| Concept | Score | Help | Questions | Last practised | Next due |
|---|---|---|---|---|---|
| binary-search | 77% | 4 | 3 | day 10 | day 12 |
| graphs | 44% | 8 | 1 | day 1 | day 20 |
| linked-list | 66% | 6 | 2 | day 9 | day 20 |
| a\\|b | 0% | 10 | 0 | – | – |
| trees | 50% | 5 | 2 | day 3 | – |

"
  assert string.contains(index.render([], day), "No concepts yet.\n")
}

pub fn local_date_test() {
  let date = index.local_date(1_765_900_000_000)
  // 2025-12-16 in UTC; a day either side in other time zones.
  assert list.contains(["2025-12-15", "2025-12-16", "2025-12-17"], date)
  assert string.length(date) == 10
}

pub fn write_keeps_my_notes_only_if_there_are_some_test() {
  let dir = temp_dir("index")
  let rows = [Row("graphs", 0.44, 8, 1, None, None)]
  let assert Ok(Nil) = index.write(dir, rows)
  let assert Ok(first) = simplifile.read(index.path(dir))
  // No My notes section is made for the index.
  assert !string.contains(first, "## My notes")
  assert string.ends_with(first, "| graphs | 44% | 8 | 1 | – | – |\n\n")

  let notes = <<"## My notes\n\nGraphs first.\r\n":utf8, 255, 10>>
  let assert Ok(Nil) =
    simplifile.write_bits(
      index.path(dir),
      bit_array.append(<<first:utf8>>, notes),
    )
  let assert Ok(Nil) =
    index.write(dir, [Row("graphs", 0.66, 6, 2, None, None), ..rows])
  let assert Ok(bits) = simplifile.read_bits(index.path(dir))
  assert memory.find_my_notes(bits) == Ok(notes)
  assert simplifile.read_directory(dir) == Ok(["index.md"])
}

fn event(n: Int, kind: String, fields: List(#(String, json.Json))) -> String {
  json.object([
    #("id", json.string("s1-" <> int.to_string(n))),
    #("concept", json.string("ignored by the replay")),
    #("session", json.string("s1")),
    #("at", json.int(1_765_900_000_000 + n)),
    #("type", json.string(kind)),
    ..fields
  ])
  |> json.to_string
}

/// A session from before v1.2: `ran` without `failing_cases`, no
/// `coach_said`.
fn old_session(questions: Int) -> List(String) {
  list.flatten([
    [event(0, "session_started", [#("r", json.int(1))])],
    list.flat_map(
      int.range(from: questions, to: 0, with: [], run: fn(acc, q) { [q, ..acc] }),
      fn(q) {
        let stem = json.string("q" <> int.to_string(q))
        [
          event(q * 10, "question_started", [
            #("stem", stem),
            #("help", json.int(10)),
          ]),
          event(q * 10 + 1, "ran", [
            #("stem", stem),
            #("passed", json.bool(True)),
            #("failing", json.int(0)),
            #("followup", json.null()),
          ]),
          event(q * 10 + 2, "question_finished", [
            #("stem", stem),
            #("rating", json.int(8)),
            #("runs_to_pass", json.int(1)),
            #("runs_total", json.int(1)),
            #("asked_hints", json.int(0)),
            #("auto_hints", json.int(0)),
            #("seconds", json.int(41)),
            #("skipped", json.bool(False)),
          ]),
        ]
      },
    ),
  ])
}

pub fn from_logs_replays_every_log_test() {
  let runs = temp_dir("index-runs")
  let logs = disk.logs(runs)
  // An old log, written before v1.2 and before due dates were kept.
  list.each(
    list.append(old_session(3), [
      event(100, "session_ended", [
        #("fsrs_rating", json.int(3)),
        #("due_at", json.int(1_766_000_000_000)),
      ]),
    ]),
    logs("binary-search").write,
  )
  list.each(old_session(1), logs("at://did:plc:x/graphs").write)
  list.each(old_session(2), logs("linked-list").write)
  // Not a log: skipped.
  let assert Ok(Nil) = simplifile.write(runs <> "/notes.txt", "hi")

  let rows = index.from_logs(runs)
  assert list.map(rows, fn(r) { r.concept })
    == ["at://did:plc:x/graphs", "binary-search", "linked-list"]
  let assert [graphs, binary, linked] = rows
  // The same score and help an old log always replayed to.
  assert binary
    == Row(
      "binary-search",
      binary.score,
      4,
      3,
      Some(1_765_900_000_032),
      Some(1_766_000_000_000),
    )
  assert float_close(binary.score, 0.77)
  assert graphs.help == 8 && graphs.questions == 1 && graphs.due_at == None
  assert linked.help == 6 && linked.questions == 2

  // No folder yet: no rows.
  assert index.from_logs(runs <> "/missing") == []
}

fn float_close(a: Float, b: Float) -> Bool {
  let d = a -. b
  d <. 0.0001 && d >. -0.0001
}

@external(erlang, "coachd_ffi", "unique")
fn unique() -> Int

@external(erlang, "os", "system_time")
fn system_time() -> Int
