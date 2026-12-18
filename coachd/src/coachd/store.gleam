//// How coachd keeps its logs: one file per concept (`coachd/runs/`) or per
//// question (`coachd/coach/`), each event stored as its JSON text, as the
//// TUI sent it or coachd wrote it. Each `apply` decodes the text again on
//// replay, so an event can grow fields, and one coachd doesn't know yet
//// (from a newer TUI) is kept whole in the log and ignored.
////
//// waggle keeps each event in an envelope (its id, the time it was written,
//// its place in the log) and drops an id it already has. Appends from the
//// TUI pass the event's own `id`, so a resend counts once, across restarts
//// too.
////
//// Logs written by coachd on waggle 0.2 held the same JSON text, without an
//// envelope. `legacy` reads them with the `id` and `at` their JSON carried,
//// so an event 0.2 wrote twice (a TUI resend, a retried append) counts
//// once, as 0.2's own check by id made it. An old event that check never
//// counted (no id, JSON that doesn't decode) is skipped.

import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/result
import waggle.{type Log}
import waggle/disk

/// The logs in `dir`, one per id. `legacy` reads a 0.2 event's JSON text:
/// its id and time if it was one the 0.2 code counted, else it fails.
pub fn logs(
  dir: String,
  legacy: Decoder(#(String, Int)),
) -> fn(String) -> Log(String) {
  disk.logs_with(dir, codec(legacy))
}

/// Every id with a log in `dir`, sorted. A folder not made yet has none.
pub fn ids(dir: String) -> Result(List(String), String) {
  disk.ids(dir) |> result.map_error(waggle.describe_log_error)
}

fn codec(legacy: Decoder(#(String, Int))) -> disk.Codec(String) {
  disk.codec(encode: bit_array.from_string, decode: fn(bits) {
    bit_array.to_string(bits) |> result.replace_error("not UTF-8")
  })
  |> disk.legacy(fn(old: Dynamic) {
    use text <- result.try(
      decode.run(old, decode.string) |> result.replace_error("not text"),
    )
    case json.parse(text, legacy) {
      Ok(#(id, at)) if id != "" -> Ok(disk.Legacy(id:, at:, event: text))
      _ -> Error("a 0.2 event coachd never counted")
    }
  })
}
