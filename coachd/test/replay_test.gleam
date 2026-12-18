//// Logs written by coachd on waggle 0.2 (the shipment at 562eaaa, driven by
//// a scripted session) still replay to the same state, history, `tune` and
//// `transcript` output. The logs are in `test/fixtures/v0_2/{runs,coach}`;
//// what that shipment printed for them is in `expected/`.
////
//// The session's events cover every kind, an id sent twice (0.2 logged it
//// twice), an unknown type, a known type missing a field, judge answers and
//// failures, and live coaches that closed, exited, timed out and were
//// stopped.

import coachd/daemon
import coachd/transcript
import coachd/tune
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/string
import simplifile

const fixture = "test/fixtures/v0_2"

/// A copy of the fixture's logs under a fresh folder, laid out as
/// `daemon.config_in` wants them.
fn copy_fixture() -> daemon.Config {
  let root =
    "build/test-tmp/replay-"
    <> int.to_string(system_time())
    <> "-"
    <> int.to_string(unique())
  let config = daemon.config_in(root)
  let assert Ok(Nil) = simplifile.create_directory_all(root <> "/coachd")
  let assert Ok(Nil) =
    simplifile.copy_directory(fixture <> "/runs", config.runs_dir)
  let assert Ok(Nil) =
    simplifile.copy_directory(fixture <> "/coach", config.coach_dir)
  config
}

fn expected(name: String) -> String {
  let assert Ok(text) = simplifile.read(fixture <> "/expected/" <> name)
  text
}

pub fn state_and_history_replay_test() {
  let config = copy_fixture()
  let out = process.new_subject()
  let assert Ok(d) = daemon.start(config, fn(line) { process.send(out, line) })
  let lines =
    ["binary-search", "graphs", "trees"]
    |> list.flat_map(fn(concept) {
      [
        "{\"op\":\"get\",\"req\":\"f-"
          <> concept
          <> "\",\"concept\":\""
          <> concept
          <> "\"}",
        "{\"op\":\"history\",\"req\":\"fh-"
          <> concept
          <> "\",\"concept\":\""
          <> concept
          <> "\"}",
      ]
    })
  let d =
    list.fold(lines, d, fn(d, line) {
      let #(d, go_on) = daemon.handle_line(d, line)
      assert go_on
      d
    })
  daemon.flush(d)
  let got = take(out, [])
  let want =
    expected("final.jsonl")
    |> string.split("\n")
    |> list.filter(fn(line) { line != "" })
  assert got == want
}

pub fn tune_replays_test() {
  let config = copy_fixture()
  let assert Ok(text) = tune.run([], config.runs_dir)
  assert text <> "\n" == expected("tune.txt")
  let assert Ok(text) =
    tune.run(["alpha_fast=0.7", "help_max_drop=3"], config.runs_dir)
  assert text <> "\n" == expected("tune2.txt")
}

pub fn transcripts_replay_test() {
  let config = copy_fixture()
  let assert Ok(list) = transcript.run([], config.coach_dir)
  assert list <> "\n" == expected("transcripts.txt")
  string.split(list, "\n")
  |> list.each(fn(question) {
    let assert Ok(text) = transcript.run([question], config.coach_dir)
    let name = "transcript-" <> string.replace(question, "/", "_") <> ".txt"
    assert text <> "\n" == expected(name)
  })
}

fn take(out: process.Subject(String), acc: List(String)) -> List(String) {
  case process.receive(out, 0) {
    Ok(line) -> take(out, [line, ..acc])
    Error(Nil) -> list.reverse(acc)
  }
}

@external(erlang, "os", "system_time")
fn system_time() -> Int

@external(erlang, "erlang", "unique_integer")
fn unique() -> Int
