# Changelog

## 0.2.0

### Breaking

- `hive.append` waits for the run to confirm the event and returns the
  state after it: `Result(state, waggle.RunError)` instead of
  `Result(Nil, actor.StartError)`. `let assert Ok(Nil) = hive.append(..)`
  becomes `let assert Ok(_) = hive.append(..)`. A run that dies before it
  confirms gets the event once more on the run that replaced it, so an event
  can land twice: skip repeated ids in `apply` when it must count once.
- `hive.start` no longer links the hive to the caller. A supervisor that
  gives up (`restart_tolerance`) stops the hive and leaves the caller
  running; calls on the stopped hive return errors. A caller that crashes
  still takes the hive down. A caller that returns normally leaves it
  running, as before.
- `hive.wake` returns `Error(InitTimeout)` instead of panicking when the
  hive doesn't answer in 10 s, and `Error(InitFailed(_))` once the hive has
  stopped.
- `background` and `race` return the pid of the process that watches the
  work, not of the work itself. Killing it still kills the work.
- `race` gives the whole race 60 s, then kills the candidates still running
  (it used to wait up to 60 s for each answer and leave stragglers running).
  A candidate that crashes now counts as rejected at once.

### Added

- `waggle.append_confirmed(run, event, timeout)`: returns once the event is
  in the log and the state, or `RunDown`, `NoReply` or `NotStarted`. Runs in
  a hive retry once on the run that replaced them.
- `waggle.snapshot_within(run, timeout)` and `hive.get(hive, id)`: read the
  state without panicking.
- `waggle.follow(run, timeout)`: subscribe and get the current state in one
  step, as `#(n, state, updates)`. `updates` receives `Applied(n, event,
  state)`.
- `hive.subscribe(hive, id)` and `hive.unsubscribe`: subscriptions the hive
  keeps per id and attaches to every new run for it, after crashes and idle
  stops. A run that replaced a crashed one sends `Current(n, state)` first.
- `hive.is_running(hive)`.
- `waggle.background_with` and `waggle.race_with`, with `waggle.options()`,
  `timeout`, `on_cancel` and `on_failure`; `waggle.defer_cleanup` for
  cleanups the work only learns of while it runs (an OS process id). Cleanups
  run when work is cancelled, times out, crashes or loses a race.
- `waggle.log_to_stderr()`: under `-noshell`, OTP prints crash and
  supervisor reports on stdout; this moves them to stderr.

### Changed

- Results of `background`, `race` and `gather` are appended with
  `append_confirmed`, so a result for a hive run that crashed meanwhile goes
  to the run that replaced it.
- `cancel` reaches `race` candidates through the race's watcher, which the
  run now tracks, and runs the cleanups of cancelled work.
- `waggle.append` and `waggle.subscribe` are unchanged, and their docs say
  what they don't guarantee.

## 0.1.0

- First release.
