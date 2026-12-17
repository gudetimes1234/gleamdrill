//// Logs kept in files, so a run's events survive the whole program stopping.
//// This plays the part of a LangGraph checkpointer, with one difference: the
//// file holds every event, not snapshots of state, so any past step can be
//// rebuilt with `waggle.state_at`.
////
//// Events are stored with Erlang's `term_to_binary`. Read a file back with
//// the same event type that wrote it.

import gleam/bit_array
import waggle.{type Log, Log}

/// A log in the file at `path`. The file and its folder are made on the first
/// write. Only one run should write to a file at a time; `waggle/hive`
/// guarantees that for its runs.
///
/// Each write is synced to disk before `append` moves on to `apply`, so an
/// event in the state is an event in the file. A write cut short by the
/// machine stopping is skipped when the file is read back. A failed write
/// crashes the run, and its supervisor, if it has one, starts it again.
///
/// ```gleam
/// let assert Ok(run) = waggle.start(disk.log("runs/r_2.log"), 0, apply)
/// ```
pub fn log(path: String) -> Log(event) {
  Log(read: fn() { read_frames(path) }, write: fn(event) {
    append_frame(path, event)
  })
}

/// One file per id in `dir`, for `waggle/hive`. The file name is the id in
/// URL-safe base64, so any string works as an id, at:// URIs included.
///
/// ```gleam
/// hive.new(disk.logs("runs"), fn(_id) { 0 }, apply)
/// ```
pub fn logs(dir: String) -> fn(String) -> Log(event) {
  fn(id) {
    log(dir <> "/" <> bit_array.base64_url_encode(<<id:utf8>>, False) <> ".log")
  }
}

@external(erlang, "waggle_ffi", "append_frame")
fn append_frame(path: String, event: event) -> Nil

@external(erlang, "waggle_ffi", "read_frames")
fn read_frames(path: String) -> List(event)
