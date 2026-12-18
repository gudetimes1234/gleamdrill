# waggle

[![Package Version](https://img.shields.io/hexpm/v/waggle)](https://hex.pm/packages/waggle)
[![Hex Docs](https://img.shields.io/badge/hex-docs-ffaff3)](https://hexdocs.pm/waggle/)

```sh
gleam add waggle
```

Agent runs as BEAM processes, for Gleam. Each run folds its events into state
with a pure `apply` function, keeps every event in a log, and comes back to the
same state after a crash by replaying that log. Every event has an id, and a
repeated id is dropped, so appends are safe to retry. Slow model calls run in
their own processes, so a run keeps answering while they're in flight, and
they can be stopped with their cleanups.

It covers the same ground as LangGraph's runtime, using what the BEAM already
has (processes, monitors, supervisors) instead of a framework. Around the
runs it has what an agent daemon needs next: projections over every run,
workers that hold a conversation, CLIs run once or kept open, a line server
on stdin and stdout, and test helpers.

| LangGraph | waggle | Test |
|---|---|---|
| State and reducers | `init(id)` and `apply(state, event) -> state` | `replay_is_deterministic_test` |
| Threads (`thread_id`) | `waggle/hive`: one run per id, started on demand, stopped when idle | `one_run_per_id_test`, `idle_run_stops_and_wakes_with_its_state_test` |
| Durable execution | Runs live under an OTP supervisor; a crashed run restarts alone and replays | `crashed_run_restarts_alone_test`, `a_thousand_runs_and_a_hundred_kills_test` |
| Checkpointers | `waggle/disk`: every event in an append-only file, synced on write, as Erlang terms or JSON | `file_log_survives_a_killed_run_test`, `disk_hive_survives_the_hive_stopping_test` |
| Time travel, forking | `state_at`, `history`, `fork`, `steps`, `fold` | `state_at_and_history_test`, `fork_from_a_past_step_test` |
| Streaming | `follow` and `hive.subscribe`: the state now, then each event and the state after it, across crashes and idle stops | `follow_misses_nothing_test`, `hive_subscription_survives_a_crash_test` |
| `Send` (map-reduce) | `gather`: every branch in its own process; a crash becomes an event | `gather_appends_every_branch_test` |
| Interrupts | A person's decision is an `append`, any time, even mid-call | `person_can_decide_mid_step_test` |
| (none) | `race`: first accepted answer wins, the rest are killed | `race_keeps_first_accepted_test` |
| (none) | `append_confirmed`, `hive.append`: return once the event is logged and applied, or say why not | `hive_run_killed_before_the_append_retries_on_the_next_test` |
| (none) | Event ids: a repeated id is dropped, across restarts, so retries never count twice | `retry_storm_with_random_kills_test`, `dedupe_across_a_hive_restart_test` |
| (none) | Codecs: an event type can change; entries it no longer knows are skipped, and 0.2 logs still read | `codec_unknown_events_are_skipped_test`, `legacy_json_log_replays_test` |
| (none) | `Work`: `stop`, `await`, `hive.cancel` and `hive.stop`, timeouts, and cleanups that run when work is stopped | `background_times_out_test`, `hive_cancel_reaches_earlier_work_test` |
| (none) | Projections: one value folded from every event of every id, with no gaps or repeats across crashes | `no_gap_or_repeat_across_kills_test`, `projection_started_after_events_sees_them_all_once_test` |
| (none) | Workers: work with an inbox that emits events as it goes, a per-message timeout, and a life beyond its run | `worker_takes_messages_and_emits_test`, `worker_outlives_its_run_test` |
| (none) | `waggle/command`: run a CLI once, with a timeout that kills its whole tree | `timeout_kills_the_tree_test`, `cancel_kills_the_command_and_its_folder_test` |
| (none) | `waggle/process`: a long-lived CLI spoken to in lines, killed with its process group | `stop_kills_children_left_behind_test`, `coach_like_worker_test` |
| (none) | `waggle/serve`: a daemon that answers JSON lines on stdin and stdout | `scripted_session_test` |

Not built: a graph builder (routing is a function you write) and Postgres or
Kafka logs.

## Example

```gleam
import waggle
import waggle/disk
import waggle/hive

// The state, and how one event changes it. Must be pure: replay depends on it.
fn apply(total: Int, event: Int) -> Int {
  total + event
}

pub fn main() {
  // One log file per id, under ./runs
  let assert Ok(bees) = hive.new(disk.logs("runs"), fn(_id) { 0 }, apply) |> hive.start

  // Wakes (or starts) the run for this id, appends to it, and returns the
  // state once the event is in the log
  let assert Ok(5) = hive.append(bees, "match-42", 5)

  // Slow work in its own process; its answer is appended when it lands
  let assert Ok(run) = hive.wake(bees, "match-42")
  let work = waggle.background(run, fn() { 10 })
  let assert Ok(Nil) = waggle.await(work, 5000)

  // Every event, read without waking the run, and folded the way it does
  let assert Ok(events) = hive.events(bees, "match-42")
  waggle.fold(events, 0, apply)
  // -> 15
}
```

## Output on stdout

A program started with `-noshell` (`gleam run`, escripts) prints OTP's reports
on stdout: a run crashing, the hive's supervisor restarting it. They come from
OTP, not waggle. If stdout carries your program's own output, such as a line
protocol, move them to stderr once at startup:

```gleam
pub fn main() {
  waggle.log_to_stderr()
  // ...
}
```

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

## Development

```sh
gleam test
gleam format --check src test
```
