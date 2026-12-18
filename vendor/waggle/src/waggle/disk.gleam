//// Logs kept in files, so a run's events survive the whole program stopping.
//// This plays the part of a LangGraph checkpointer, with one difference: the
//// file holds every event, not snapshots of state, so any past step can be
//// rebuilt with `waggle.state_at`.
////
//// Each event is a frame: its envelope (`id`, `at`, `n`), a checksum, and
//// the event as its codec wrote it. The default codec, `terms()`, stores
//// Erlang terms, which read back only with the event type that wrote them.
//// A codec of your own, such as `json`, lets the event type change: an entry
//// the codec can't decode any more is skipped (`on_unknown`), not a crash.
////
//// ## Reading
////
//// Reading never crashes on a file's contents. A frame cut short at the end
//// (the machine stopped mid-write) was never confirmed and is left out.
//// Damaged bytes in the middle are skipped, and reading carries on at the
//// next good frame. Reading while a run writes to the file is safe: you get
//// the events whose writes had finished, and an event being written is
//// left out as cut short.
////
//// ## Files written by waggle 0.1 and 0.2
////
//// waggle 0.1 and 0.2 wrote bare events, with no envelope. Their frames can
//// sit in the same file as new ones (an old log that a 0.3 run appends to),
//// and they read back with `id` `""`, `at` 0 and `n` their place in the
//// file.
//// With `terms()` and an unchanged event type that just works. With any other
//// codec, or a changed type, say how to read them with `legacy`.

import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import waggle.{type Log, type LogError, type Logged, Logged}

/// How events become bytes in a file, and back. Make one with `codec`,
/// `terms` or `json`.
pub opaque type Codec(event) {
  Codec(
    encode: fn(event) -> BitArray,
    decode: fn(BitArray) -> Result(event, String),
    legacy: Option(fn(Dynamic) -> Result(Legacy(event), String)),
    on_unknown: OnUnknown,
  )
}

/// What to do with an entry the codec can't decode: a variant the event type
/// no longer has, a field that changed type.
pub type OnUnknown {
  /// Leave it out of the events. Its id still counts, so appending it again
  /// is dropped as a repeat, and its `n` still counts, so the next event
  /// comes after it. `waggle.read_contents` lists it. The default.
  Skip
  /// Fail the read with `waggle.Undecodable`, so a run on the log doesn't
  /// start. For apps that would rather stop than leave an event out.
  Fail
}

/// An event read from a waggle 0.1 or 0.2 frame, and the id and time to give it.
/// Use `""` and 0 when the old event has neither.
pub type Legacy(event) {
  Legacy(id: String, at: Int, event: event)
}

/// A codec from your own two functions. `decode` returns `Error(reason)` for
/// bytes it can't read; those entries go to `on_unknown`.
///
/// ```gleam
/// disk.codec(
///   encode: fn(event) { bit_array.from_string(to_text(event)) },
///   decode: fn(bits) {
///     bit_array.to_string(bits)
///     |> result.replace_error("not UTF-8")
///     |> result.try(from_text)
///   },
/// )
/// ```
pub fn codec(
  encode encode: fn(event) -> BitArray,
  decode decode: fn(BitArray) -> Result(event, String),
) -> Codec(event) {
  Codec(encode:, decode:, legacy: None, on_unknown: Skip)
}

/// Events as Erlang terms (`term_to_binary`), the default. Any Gleam value
/// works, but a file reads back only with the event type that wrote it:
/// rename a variant or change its fields, and old entries no longer match.
/// Reads waggle 0.1 and 0.2 frames as they are.
pub fn terms() -> Codec(event) {
  Codec(
    encode: term_to_binary,
    decode: fn(bits) { decode_term(bits) |> result.map(coerce) },
    legacy: Some(fn(old) { Ok(Legacy(id: "", at: 0, event: coerce(old))) }),
    on_unknown: Skip,
  )
}

/// Events as JSON text, with your encoder and decoder. The event type can
/// change: add a variant, or a field the decoder gives a default, and old
/// entries still decode; ones that don't go to `on_unknown`.
///
/// ```gleam
/// fn to_json(event: Event) -> json.Json {
///   case event {
///     Asked(question) ->
///       json.object([
///         #("type", json.string("asked")),
///         #("question", json.string(question)),
///       ])
///     Answered(score) ->
///       json.object([
///         #("type", json.string("answered")),
///         #("score", json.int(score)),
///       ])
///   }
/// }
///
/// fn decoder() -> decode.Decoder(Event) {
///   use kind <- decode.field("type", decode.string)
///   case kind {
///     "asked" -> {
///       use question <- decode.field("question", decode.string)
///       decode.success(Asked(question))
///     }
///     "answered" -> {
///       use score <- decode.field("score", decode.int)
///       decode.success(Answered(score))
///     }
///     _ -> decode.failure(Asked(""), "Event")
///   }
/// }
///
/// hive.new(disk.logs_with("runs", disk.json(to_json, decoder())), init, apply)
/// ```
pub fn json(
  encode: fn(event) -> json.Json,
  decoder: decode.Decoder(event),
) -> Codec(event) {
  codec(
    encode: fn(event) {
      encode(event) |> json.to_string |> bit_array.from_string
    },
    decode: fn(bits) {
      json.parse_bits(bits, decoder)
      |> result.map_error(describe_json_error)
    },
  )
}

fn describe_json_error(error: json.DecodeError) -> String {
  case error {
    json.UnexpectedEndOfInput -> "the JSON ends early"
    json.UnexpectedByte(byte) -> "unexpected byte in the JSON: " <> byte
    json.UnexpectedSequence(text) -> "unexpected text in the JSON: " <> text
    json.UnableToDecode(errors) ->
      "the JSON doesn't fit the decoder: "
      <> string.join(
        list.map(errors, fn(e) {
          "expected "
          <> e.expected
          <> ", found "
          <> e.found
          <> " at "
          <> string.join(e.path, ".")
        }),
        "; ",
      )
  }
}

/// What to do with entries the codec can't decode. `Skip` unless set.
pub fn on_unknown(codec: Codec(event), policy: OnUnknown) -> Codec(event) {
  Codec(..codec, on_unknown: policy)
}

/// How to read frames written by waggle 0.1 or 0.2: `upgrade` gets each old event
/// as it was stored (the Erlang term of the 0.2 event type) and returns the
/// event to use, with an id and a time if the old event carried them.
/// An `Error` goes to `on_unknown`.
///
/// Giving old events their own ids matters if 0.2 wrote some twice (an
/// append retried after a crash): a replay then drops the repeat, as it
/// would for a new log.
///
/// ```gleam
/// // 0.2 stored each event as its JSON text, with "id" and "at" in it.
/// disk.json(to_json, decoder())
/// |> disk.legacy(fn(old) {
///   use text <- result.try(
///     decode.run(old, decode.string) |> result.replace_error("not text"),
///   )
///   use #(id, at) <- result.try(
///     json.parse(text, id_and_at()) |> result.replace_error("no id"),
///   )
///   json.parse(text, decoder())
///   |> result.map(fn(event) { disk.Legacy(id:, at:, event:) })
///   |> result.replace_error("unknown event")
/// })
/// ```
pub fn legacy(
  codec: Codec(event),
  upgrade: fn(Dynamic) -> Result(Legacy(event), String),
) -> Codec(event) {
  Codec(..codec, legacy: Some(upgrade))
}

/// A log in the file at `path`, with the `terms()` codec. The file and its
/// folder are made on the first write. Only one run should write to a file
/// at a time; `waggle/hive` guarantees that for its runs.
///
/// Each write is synced to disk before the run applies the event, so an
/// event in the state is an event in the file. A write that fails is an
/// error for the append (`waggle.LogFailed`), and the event is not applied.
///
/// ```gleam
/// let assert Ok(run) = waggle.start(disk.log("runs/r_2.log"), 0, apply)
/// ```
pub fn log(path: String) -> Log(event) {
  log_with(path, terms())
}

/// `log` with your own codec.
///
/// ```gleam
/// disk.log_with("runs/r_2.log", disk.json(to_json, decoder()))
/// ```
pub fn log_with(path: String, codec: Codec(event)) -> Log(event) {
  waggle.new_log(read: fn() { read_file(path, codec) }, write: fn(logged) {
    write_entry(
      path,
      logged.id,
      logged.at,
      logged.n,
      codec.encode(logged.event),
    )
    |> result.map_error(waggle.WriteFailed)
  })
}

/// One file per id in `dir`, for `waggle/hive`, with the `terms()` codec.
/// The file name is the id in URL-safe base64 (see `path`), so any string
/// works as an id, at:// URIs included.
///
/// ```gleam
/// hive.new(disk.logs("runs"), fn(_id) { 0 }, apply)
/// ```
pub fn logs(dir: String) -> fn(String) -> Log(event) {
  logs_with(dir, terms())
}

/// `logs` with your own codec.
///
/// ```gleam
/// hive.new(disk.logs_with("runs", disk.json(to_json, decoder())), init, apply)
/// ```
pub fn logs_with(dir: String, codec: Codec(event)) -> fn(String) -> Log(event) {
  fn(id) { log_with(path(dir, id), codec) }
}

/// The file `logs(dir)` keeps the log for `id` in.
///
/// ```gleam
/// disk.path("runs", "match-42")
/// // -> "runs/bWF0Y2gtNDI.log"
/// ```
pub fn path(dir: String, id: String) -> String {
  dir <> "/" <> bit_array.base64_url_encode(<<id:utf8>>, False) <> ".log"
}

/// The id a log file is for: the other way round from `path`. Takes a file
/// name or a path. `Error(Nil)` for a file that isn't a log `logs` made.
///
/// ```gleam
/// disk.id_of("runs/bWF0Y2gtNDI.log")
/// // -> Ok("match-42")
/// ```
pub fn id_of(file: String) -> Result(String, Nil) {
  let name = string.split(file, "/") |> list.last |> result.unwrap(file)
  use stem <- result.try(case string.ends_with(name, ".log") {
    True -> Ok(string.drop_end(name, 4))
    False -> Error(Nil)
  })
  use bits <- result.try(bit_array.base64_url_decode(stem))
  bit_array.to_string(bits)
}

/// Every id with a log in `dir`, sorted. Other files are left out. A folder
/// that doesn't exist yet has none.
///
/// ```gleam
/// let assert Ok(ids) = disk.ids("runs")
/// list.map(ids, fn(id) { hive.events(bees, id) })
/// ```
pub fn ids(dir: String) -> Result(List(String), LogError) {
  list_dir(dir)
  |> result.map(fn(names) {
    list.filter_map(names, id_of) |> list.sort(string.compare)
  })
  |> result.map_error(fn(reason) { waggle.ReadFailed(dir <> ": " <> reason) })
}

// ---------------------------------------------------------------- reading

type Entry {
  V3(id: String, at: Int, n: Int, event: BitArray)
  V2(event: Dynamic)
  Corrupt(offset: Int)
}

type Decoded(event) {
  Event(Logged(event))
  Unknown(waggle.Skipped)
  Damaged(waggle.Skipped)
}

fn read_file(
  path: String,
  codec: Codec(event),
) -> Result(waggle.Contents(event), LogError) {
  use entries <- result.try(
    read_entries(path)
    |> result.map_error(fn(reason) { waggle.ReadFailed(path <> ": " <> reason) }),
  )
  use #(events, skipped, _) <- result.map(
    list.try_fold(entries, #([], [], 0), fn(acc, entry) {
      let #(events, skipped, last_n) = acc
      case decode_entry(entry, codec, last_n), codec.on_unknown {
        Event(logged), _ -> Ok(#([logged, ..events], skipped, logged.n))
        Unknown(skip), Fail ->
          Error(waggle.Undecodable(skip.id, skip.n, skip.reason))
        // Damaged bytes are skipped whatever the policy: they are what a
        // write cut short leaves behind once more is appended after it.
        Unknown(skip), Skip | Damaged(skip), _ ->
          Ok(#(events, [skip, ..skipped], int.max(last_n, skip.n)))
      }
    }),
  )
  waggle.Contents(events: list.reverse(events), skipped: list.reverse(skipped))
}

fn decode_entry(
  entry: Entry,
  codec: Codec(event),
  last_n: Int,
) -> Decoded(event) {
  case entry {
    V3(id:, at:, n:, event:) ->
      case codec.decode(event) {
        Ok(event) -> Event(Logged(id:, at:, n:, event:))
        Error(reason) -> Unknown(waggle.Skipped(id:, at:, n:, reason:))
      }
    V2(event:) -> {
      let n = last_n + 1
      case codec.legacy {
        Some(upgrade) ->
          case upgrade(event) {
            Ok(Legacy(id:, at:, event:)) -> Event(Logged(id:, at:, n:, event:))
            Error(reason) -> Unknown(waggle.Skipped(id: "", at: 0, n:, reason:))
          }
        None ->
          Unknown(waggle.Skipped(
            id: "",
            at: 0,
            n:,
            reason: "written by waggle 0.2: read it with disk.legacy",
          ))
      }
    }
    Corrupt(offset:) ->
      Damaged(waggle.Skipped(
        id: "",
        at: 0,
        n: 0,
        reason: "damaged bytes at byte " <> int.to_string(offset),
      ))
  }
}

@external(erlang, "waggle_ffi", "write_entry")
fn write_entry(
  path: String,
  id: String,
  at: Int,
  n: Int,
  event: BitArray,
) -> Result(Nil, String)

@external(erlang, "waggle_ffi", "read_entries")
fn read_entries(path: String) -> Result(List(Entry), String)

@external(erlang, "waggle_ffi", "list_dir")
fn list_dir(dir: String) -> Result(List(String), String)

@external(erlang, "erlang", "term_to_binary")
fn term_to_binary(term: a) -> BitArray

@external(erlang, "waggle_ffi", "decode_term")
fn decode_term(bits: BitArray) -> Result(Dynamic, String)

@external(erlang, "waggle_ffi", "coerce")
fn coerce(value: a) -> b
