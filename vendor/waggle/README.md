# waggle

[![Package Version](https://img.shields.io/hexpm/v/waggle)](https://hex.pm/packages/waggle)
[![Hex Docs](https://img.shields.io/badge/hex-docs-ffaff3)](https://hexdocs.pm/waggle/)

Event-sourced agent runs for Gleam on the BEAM. Each run is a process that
folds its events into state with a pure `apply` function and keeps every
event in a log. A run that crashes is restarted and replays its log back to
the same state, without calling a model twice: the model's answers are
already events in the log. Slow model calls run in their own processes, so a
run keeps answering while they're in flight, and they can be stopped along
with the programs they started.

```sh
gleam add waggle
```

## Example

```gleam
import gleam/int
import gleam/io
import waggle
import waggle/disk
import waggle/hive

// How one event changes the state. Pure: a replay depends on it.
fn apply(total: Int, event: Int) -> Int {
  total + event
}

pub fn main() {
  // One run per id, each with a log file under ./runs.
  let assert Ok(bees) =
    hive.new(disk.logs("runs"), fn(_id) { 0 }, apply) |> hive.start

  // Wakes the run for "match-42" (starting it and replaying its log if it
  // is asleep), appends to it, and returns the state once the event is on
  // disk.
  let assert Ok(total) = hive.append(bees, "match-42", 5)

  // Slow work, such as a model call, runs in its own process. What it
  // returns is appended as an event when it lands.
  let assert Ok(run) = hive.wake(bees, "match-42")
  let work = waggle.background(run, fn() { 10 })
  let assert Ok(Nil) = waggle.await(work, 5000)

  let assert Ok(after) = hive.get(bees, "match-42")
  io.println(int.to_string(total) <> " then " <> int.to_string(after))
  // The first time: "5 then 15". The second: "20 then 30", read back from
  // the log.
  hive.stop(bees)
}
```

For a whole program, see
[`examples/todo_daemon`](https://tangled.org/gudetimes.tngl.sh/waggle/blob/v0.3.0/examples/todo_daemon/README.md)
in the repository: a daemon that answers JSON lines on stdin and stdout,
keeps its lists in JSON log files, keeps a summary file up to date from
every list, and sorts a list by running `sort`. Its README has a session to
try.

## Compared with LangGraph

waggle covers the same ground as LangGraph's runtime with what the BEAM
already has (processes, monitors, supervisors) instead of a graph engine.
The last column names a test that shows it.

| LangGraph | waggle | Test |
|---|---|---|
| State and reducers | `init(id)` and `apply(state, event) -> state` | `replay_is_deterministic_test` |
| Threads (`thread_id`) | `waggle/hive`: one run per id, started on demand, stopped when idle | `one_run_per_id_test`, `idle_run_stops_and_wakes_with_its_state_test` |
| Durable execution | Runs live under an OTP supervisor; a crashed run restarts alone and replays | `crashed_run_restarts_alone_test`, `a_thousand_runs_and_a_hundred_kills_test` |
| Checkpointers | `waggle/disk`: every event in an append-only file, synced on write, as Erlang terms or JSON | `file_log_survives_a_killed_run_test`, `disk_hive_survives_the_hive_stopping_test` |
| Time travel, forking | `state_at`, `history`, `fork`, `steps`, `fold` | `state_at_and_history_test`, `fork_from_a_past_step_test` |
| Streaming | `follow` and `hive.subscribe`: the state now, then each event and the state after it, across crashes and idle stops | `follow_misses_nothing_test`, `hive_subscription_survives_a_crash_test` |
| Custom stream data (`get_stream_writer`) | `emit` from a worker: an event in the log before the work ends | `worker_takes_messages_and_emits_test` |
| `Send` (map-reduce) | `gather`: every branch in its own process; a crash becomes an event | `gather_appends_every_branch_test` |
| Interrupts | A person's decision is an `append`, any time, even mid-call | `person_can_decide_mid_step_test` |
| (none) | `race`: the first accepted answer wins, the rest are killed | `race_keeps_first_accepted_test` |
| (none) | `hive.append`, `append_confirmed`: return once the event is logged and applied, or say why not | `hive_run_killed_before_the_append_retries_on_the_next_test` |
| (none) | Event ids: a repeated id is dropped, across restarts, so retries never count twice | `retry_storm_with_random_kills_test`, `dedupe_across_a_hive_restart_test` |
| (none) | Codecs: the event type can change; entries it no longer knows are skipped, and 0.1 and 0.2 logs still read | `codec_unknown_events_are_skipped_test`, `legacy_json_log_replays_test` |
| (none) | `Work`: `stop`, `await`, `hive.cancel`, `hive.stop`, timeouts, and cleanups that run when work is stopped | `background_times_out_test`, `hive_cancel_reaches_earlier_work_test` |
| (none) | Projections: one value folded from every event of every id, with no gaps or repeats across crashes | `no_gap_or_repeat_across_kills_test`, `projection_started_after_events_sees_them_all_once_test` |
| (none) | Workers: work with an inbox, a timeout per message, and a life beyond the run that started it | `worker_outlives_its_run_test` |
| (none) | `waggle/command`: run a CLI once, with a timeout that kills its whole process tree | `timeout_kills_the_tree_test`, `cancel_kills_the_command_and_its_folder_test` |
| (none) | `waggle/process`: a long-lived CLI spoken to in lines, killed with its process group | `stop_kills_children_left_behind_test`, `coach_like_worker_test` |
| (none) | `waggle/serve`: a daemon that answers lines on stdin and stdout | `scripted_session_test` |

Not built: a graph builder (routing is a function you write), and logs in
Postgres or Kafka (a log is two functions, `waggle.new_log(read:, write:)`,
so you can write one).

## Modules

| Module | What it does |
|---|---|
| `waggle` | One run: `start`, `append`, `snapshot`, `follow`; work with `background`, `race`, `gather` and `start_worker`; replay with `fold`, `steps`, `state_at`, `history`, `fork` |
| `waggle/hive` | Many runs, one per id, under a supervisor: woken on demand, stopped when idle, with lasting subscriptions and projections |
| `waggle/disk` | Logs in files, checksummed and synced, with Erlang-term or JSON codecs, and a reader for 0.1 and 0.2 files |
| `waggle/command` | Run a program once and collect its output, with stdin, a timeout and temp folders; never through a shell |
| `waggle/process` | Keep a program running and talk to it in lines; stopping it kills its whole process group |
| `waggle/serve` | A line server over stdin and stdout, for a daemon another program drives |
| `waggle/testing` | Temp folders, kill and wait, `eventually`, chaos (a process that keeps killing another) and leftover OS process checks |

## Guides

- [Getting started](https://hexdocs.pm/waggle/getting-started.html): one run, built up step by step
- [Rules for apply](https://hexdocs.pm/waggle/rules-for-apply.html): what `apply` may and may not do
- [Coming from LangGraph](https://hexdocs.pm/waggle/coming-from-langgraph.html): each LangGraph feature and its waggle version
- [Projections](https://hexdocs.pm/waggle/projections.html): one value kept up to date from every run in a hive
- [Workers](https://hexdocs.pm/waggle/workers.html): work that takes messages and emits events as it goes
- [Running commands](https://hexdocs.pm/waggle/running-commands.html): a CLI run once, with timeouts and cleanup
- [Long-lived programs](https://hexdocs.pm/waggle/long-lived-programs.html): a CLI kept open and spoken to in lines
- [Serving lines over stdin and stdout](https://hexdocs.pm/waggle/serving-lines.html): a daemon another program drives
- [Testing](https://hexdocs.pm/waggle/testing.html): temp folders, kills, chaos and polling for tests
- [Upgrading from 0.1 or 0.2](https://hexdocs.pm/waggle/upgrading.html): every breaking change, with code before and after

## Requirements

- Erlang/OTP 27 or later: `gleam_json` 3 uses OTP's own `json` module.
- `waggle/command`, `waggle/process` and the OS process checks in
  `waggle/testing` run on Linux and macOS, not Windows: they use `/bin/sh`,
  `ps` and `kill`. The rest of waggle runs wherever the BEAM does.

## Output on stdout

A program started with `-noshell` (`gleam run`, escripts) prints OTP's
reports on stdout: a run crashing, the hive's supervisor restarting it. They
come from OTP, not waggle. If stdout carries your program's own output, such
as a line protocol, call `waggle.log_to_stderr()` once at startup to move
them to stderr. `waggle/serve` does this for you.

## Development

```sh
gleam test
gleam format --check src test
```

The code samples in this README and in `docs/` live in `test/docs/`, where
`gleam test` compiles them and runs most of them. `test/docs_test.gleam`
fails when a sample in the docs no longer matches its copy there.
