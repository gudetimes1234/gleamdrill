import coachd/index.{Row}
import coachd/memory
import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import simplifile
import waggle/testing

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
  let dir = testing.temp_dir("index")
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
