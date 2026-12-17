# waggle

[![Package Version](https://img.shields.io/hexpm/v/waggle)](https://hex.pm/packages/waggle)
[![Hex Docs](https://img.shields.io/badge/hex-docs-ffaff3)](https://hexdocs.pm/waggle/)

```sh
gleam add waggle
```

Agent runs as BEAM processes, for Gleam. Each run folds its events into state
with a pure `apply` function, keeps every event in a log, and comes back to the
same state after a crash by replaying that log. Slow model calls run in their
own processes, so a run keeps answering while they're in flight.

It covers the same ground as LangGraph's runtime, using what the BEAM already
has (processes, monitors, supervisors) instead of a framework.

| LangGraph | waggle | Test |
|---|---|---|
| State and reducers | `init(id)` and `apply(state, event) -> state` | `replay_is_deterministic_test` |
| Threads (`thread_id`) | `waggle/hive`: one run per id, started on demand, stopped when idle | `one_run_per_id_test`, `idle_run_stops_and_wakes_with_its_state_test` |
| Durable execution | Runs live under an OTP supervisor; a crashed run restarts alone and replays | `crashed_run_restarts_alone_test`, `a_thousand_runs_and_a_hundred_kills_test` |
| Checkpointers | `waggle/disk`: every event in an append-only file, synced on write | `file_log_survives_a_killed_run_test`, `disk_hive_survives_the_hive_stopping_test` |
| Time travel, forking | `state_at`, `history`, `fork` | `state_at_and_history_test`, `fork_from_a_past_step_test` |
| Streaming | `follow` and `hive.subscribe`: the state now, then each event and the state after it, across crashes and idle stops | `follow_misses_nothing_test`, `hive_subscription_survives_a_crash_test` |
| `Send` (map-reduce) | `gather`: every branch in its own process; a crash becomes an event | `gather_appends_every_branch_test` |
| Interrupts | A person's decision is an `append`, any time, even mid-call | `person_can_decide_mid_step_test` |
| (none) | `race`: first accepted answer wins, the rest are killed | `race_keeps_first_accepted_test` |
| (none) | `append_confirmed`, `hive.append`: return once the event is logged and applied, or say why not | `appends_survive_a_run_killed_at_random_test` |
| (none) | `background_with`, `race_with`: timeouts, and cleanups that run when work is cancelled | `background_times_out_test`, `cancel_runs_cleanups_test` |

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
  waggle.background(run, fn() { 10 })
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

## Development

```sh
gleam test
gleam format --check src test
```
