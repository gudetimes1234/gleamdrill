# Changelog

## 0.3.0

Shaped by the first app built on waggle, which had written each of these by
hand. Most signatures change: the
[upgrading guide](https://hexdocs.pm/waggle/upgrading.html) takes you through
them in the order the compiler finds them.

0.2.0 was never published to Hex. Coming from 0.1.0, read the 0.2.0 section
below too: its changes are part of this release.

Requirements: Erlang/OTP 27 or later (waggle now depends on `gleam_json` 3,
which uses OTP's `json` module). `waggle/command`, `waggle/process` and the
OS process checks in `waggle/testing` run on Linux and macOS only.

### Added

Events and logs:

- Every event is kept in an envelope, `Logged(id:, at:, n:, event:)`. The
  run stamps `at` (ms, system time) and `n` (its place in the log) when it
  writes the event; a replay reads them back, so `apply` stays pure.
  `waggle.start_logged` and `hive.new_logged` take an `apply` that gets the
  envelope.
- A run drops an event whose id it already has, before writing it, and
  answers `Ok` with its state. The ids come back on replay, so this holds
  across restarts, and retries never count twice.
- `waggle.append_with_id(run, id, event, timeout)` appends under your own id;
  `waggle.new_id()` makes one (26 characters, unique, sortable).
  `hive.append_with_id(hive, id, event, event_id:)` does the same through a
  hive, with the hive's retries and timeout, and
  `hive.append_with(hive, id, event, event_id:, retries:, timeout:)` with
  your own.
- `hive.append` tries again (3 more times unless `hive.append_retries`) on a
  run that died or didn't answer, under the same event id.
- `waggle.new_log(read:, write:)`, `waggle.read`, `waggle.read_contents` (with
  the entries the log skipped) and `waggle.write`, with `Contents`, `Skipped`
  and `LogError`.
- `waggle.fold`, `waggle.steps` and their `_logged` versions fold any list of
  events the way a run does. `hive.events(hive, id)` reads an id's log
  without waking its run.
- Codecs for `waggle/disk`: `disk.logs_with(dir, codec)` and
  `disk.log_with(path, codec)`, with `disk.terms()` (the default),
  `disk.json(encode, decoder)` or `disk.codec(encode:, decode:)`. An entry
  the codec can't decode is skipped and its id still counts
  (`disk.on_unknown(codec, disk.Skip)`, the default), or fails the read
  (`disk.Fail`). `disk.legacy(codec, upgrade)` reads 0.1 and 0.2 frames with
  any codec.
- `disk.ids(dir)`, `disk.path(dir, id)` and `disk.id_of(file)` list and
  locate the files `disk.logs` makes.

Work:

- `waggle.stop(work)`, `waggle.stop_all(works)`, `waggle.await(work,
  timeout)` and `waggle.is_running(work)` on the `Work` that `background`,
  `race` and `gather` return.
- `waggle.gather_with(run, branches, done, options)`, with a timeout for the
  whole gather.
- `hive.cancel(hive, id)` stops all work of an id, including work started by
  an earlier run of it, and waits for the cleanups. `hive.stop(hive)` stops
  all work, waits, and stops the hive.
- A hive run that replaces a crashed one takes over the work its id left
  running: it doesn't stop for idleness while that work is busy, and
  `waggle.cancel` on it reaches that work.
- Workers: `waggle.start_worker(run, fn(inbox, emit) -> event, options)`
  returns a `Worker(msg)`. `waggle.send(worker, msg)` (or `waggle.inbox`)
  reaches its inbox; `emit(event)` appends an event before the work ends,
  confirmed; `waggle.work(worker)` is the worker as `Work`. A worker outlives
  the run that started it and carries on with the run that replaced it.
  `waggle.reply_timeout(options, ms)` gives each message a deadline. A
  worker's `on_failure` gets a `WorkerFailure`: `WorkerTimedOut`,
  `ReplyTimedOut` or `WorkerCrashed(reason)`.

Hives:

- Projections: `hive.project(hive, ids:, init:, handle:)` folds every event
  of every id into one value, reading the logs on start and following every
  run after, once per event, in log order, across crashes, restarts and idle
  stops. `hive.caught_up(projection, timeout)` waits until it has handled
  every event applied before the call. `hive.stop_projection` stops one.
- `hive.project_with(hive, ids:, init:, replay:, replayed:, handle:)` tells
  the start apart: `replay` folds the events read from the logs on start,
  `replayed` runs once with their value, and `handle` gets every event
  after, so side effects needn't run once per old event at every start.
- Timeouts on the config: `hive.wake_timeout`, `hive.append_timeout`,
  `hive.get_timeout` and `hive.append_retries`.

Runs:

- `waggle.follow_into(run, subject, timeout)` and `waggle.unfollow` are
  public: one subject can follow many runs.
- `waggle.id(run)` (the hive id it was woken for) and `waggle.n(run)`.
- `waggle.describe_error` and `waggle.describe_log_error` turn errors into
  sentences.

New modules:

- `waggle/command`: run a program once, with arguments that never pass
  through a shell, a working folder, stdin from a string, a file or nothing
  (always ending), and a timeout. stdout and stderr come back apart. On
  timeout, when the work running it is stopped, or when its caller dies, the
  program's whole process tree and process group are killed.
  `command.temp_dir()` and `command.with_temp_dir` make folders removed with
  the work or process that made them.
- `waggle/process`: a long-lived program spoken to in lines. `start`,
  `send_line`, `Line` and `Exited` messages to the owner (`receive`, or
  `select` into a selector), and `stop`, which kills the program, its tree
  and its process group, as does the owner ending.
- `waggle/serve`: a line server over stdin and stdout, with a ready line,
  UTF-8, OTP's reports on stderr, the end of stdin as a stop, and a crash
  halting with exit code 70.
- `waggle/testing`: `temp_dir`, `kill_and_wait`, `eventually`,
  `chaos`/`stop_chaos`, `os_processes_matching` and `os_process_alive`.

Docs: guides for projections, workers, running commands, long-lived
programs, serving lines, testing and upgrading. Every code sample in the
README and the guides is compiled (and most are run) by `gleam test`.
`examples/todo_daemon` in the repository is a small daemon that uses most of
the above, with a test that drives it end to end.

### Changed (breaking)

Each change below shows code before (0.1, or 0.2 where it differs) and
after.

- **One error type.** `start_log`, `start_logs`, `start`, `wake`, `append`,
  `get`, `subscribe` and `hive.start` return `waggle.RunError`: `RunDown`,
  `NoReply`, `StartFailed`, `LogFailed(LogError)` or `HiveStopped`.
  `actor.StartError` no longer appears, and 0.2's `NotStarted(_)` is gone
  (it is `HiveStopped`, `StartFailed(_)`, or `NoReply` for a wake that timed
  out).

  ```gleam
  // before (0.1)
  let assert Ok(Nil) = hive.append(bees, "match-42", 5)
  // after
  let assert Ok(total) = hive.append(bees, "match-42", 5)
  ```

- **`snapshot` returns a `Result`** (waiting 5 s) instead of panicking.

  ```gleam
  // before
  let total = waggle.snapshot(run)
  // after
  let assert Ok(total) = waggle.snapshot(run)
  ```

- **`Log` is opaque.** Read it with `waggle.read`, which returns
  `Result(List(Logged(event)), LogError)`, and build one with
  `waggle.new_log`, whose `read` and `write` return `Result`s. A write that
  fails is `LogFailed(_)` for the append, and the event is not applied (it
  used to crash the run).

  ```gleam
  // before
  let events = log.read()
  let mine = waggle.Log(read: db_all, write: db_insert)
  // after
  let assert Ok(logged) = waggle.read(log)
  let events = list.map(logged, fn(logged) { logged.event })
  let mine =
    waggle.new_log(
      read: fn() { Ok(waggle.Contents(events: db_all(), skipped: [])) },
      write: db_insert,
    )
  ```

- **`state_at`, `history` and `fork` return `Result`s**, and `state_at`
  counts by `n`.

  ```gleam
  // before
  let past = waggle.state_at(log, 0, apply, 2)
  waggle.fork(log, 2, other)
  // after
  let assert Ok(past) = waggle.state_at(log, 0, apply, 2)
  let assert Ok(Nil) = waggle.fork(log, 2, other)
  ```

- **`background`, `race` and `gather` return a `Work`**, not a `Pid`. Stop
  it with `waggle.stop`, which waits for its cleanups.

  ```gleam
  // before
  let pid = waggle.background(run, ask_the_model)
  process.kill(pid)
  // after
  let work = waggle.background(run, ask_the_model)
  waggle.stop(work)
  ```

- **`race` has no time limit of its own** (0.1 gave each candidate 60 s,
  0.2 the whole race).

  ```gleam
  // before
  waggle.race(run, candidates, accept)
  // after, to keep the limit
  waggle.race_with(run, candidates, accept, waggle.options() |> waggle.timeout(60_000))
  ```

- **One update type.** `Step` and `waggle.subscribe` (0.1) are gone, and
  0.2's `Applied(n:, event:, state:)` holds the event in its envelope:
  `Applied(logged:, state:)`. `Current(n:, state:)` is unchanged.

  ```gleam
  // before (0.1)
  let steps = waggle.subscribe(run)
  let assert Ok(waggle.Step(event:, state:)) = process.receive(steps, 1000)
  // before (0.2)
  let assert Ok(waggle.Applied(n:, event:, state:)) = process.receive(updates, 1000)
  // after
  let assert Ok(#(_n, _state, updates)) = waggle.follow(run, 1000)
  let assert Ok(waggle.Applied(logged: waggle.Logged(n:, event:, ..), state:)) =
    process.receive(updates, 1000)
  ```

- **One failure type per kind of work** (0.2). `Ending` and `Cancelled` are
  gone: `background_with` gets a `BackgroundFailure` (`TimedOut`,
  `Crashed`), `race_with` a `RaceFailure` (`RaceTimedOut`, `NoneAccepted`),
  `gather_with` a `BranchFailure` for each branch (`BranchTimedOut`,
  `BranchCrashed`), and the new workers a `WorkerFailure`. Stopped work
  appends nothing.

  ```gleam
  // before (0.2)
  waggle.on_failure(options, fn(ending) {
    case ending {
      waggle.Crashed(reason) -> ModelFailed(reason)
      _ -> ModelFailed("timed out")
    }
  })
  // after, for background_with
  waggle.on_failure(options, fn(failure) {
    case failure {
      waggle.TimedOut -> ModelFailed("timed out")
      waggle.Crashed(reason) -> ModelFailed(reason)
    }
  })
  ```

- **Repeated event ids are dropped.** An app that kept a `seen` set in its
  state, or an `applied` counter to spot repeats, can remove it. Nothing
  else changes for events appended without an id of their own: each gets a
  new one.

  ```gleam
  // before
  Answered(id:, ..) ->
    case set.contains(state.seen, id) {
      True -> state
      False -> Match(..count(state, event), seen: set.insert(state.seen, id))
    }
  // after: pass the id, and apply only counts
  hive.append_with_id(bees, "match-42", event, event_id: id)
  ```

- **Log files gain an envelope and a checksum.** 0.1 and 0.2 files still
  read (with `terms()` and an unchanged event type as they are, otherwise
  through `disk.legacy`), and a 0.3 run can append to them. Once it has,
  0.1 and 0.2 can no longer read the file.

  ```gleam
  // after, for an app that moves its 0.2 logs to JSON
  disk.json(to_json, decoder())
  |> disk.legacy(fn(old) { upgrade(old) })
  ```

- **Internals are gone from `waggle`.** `ask_snapshot`, `RunMsg`, `attach`
  and `detach` were public for `waggle/hive`; `start_run` is still there,
  marked internal, with other arguments.

  ```gleam
  // before
  waggle.ask_snapshot(run, reply)
  // after
  waggle.snapshot(run)
  ```

### Fixed

- Stopping work on a hive run (`waggle.stop`, `hive.cancel`, `hive.stop`)
  waits until a `waggle/command` program it was running, and that
  program's process group, are killed, as it already did on a plain run.
  The command's guard and the work's cleanup raced to kill it, and the one
  that lost returned at once, so an app that halted right after
  `hive.stop` could leave the program running.
- Reading a log file never crashes. Damaged bytes in the middle of a file
  crashed the run on replay (or ended the read early, leaving later events
  out); now the damaged frame is skipped and reading carries on at the next
  good one. A file that can't be read is `StartFailed` for the run instead
  of a crash.
- A frame cut short at the end of a 0.2 file, followed by a frame written by
  0.3, no longer hides the new event.
- A hive started by a process that returns right away no longer stops: the
  hive watches its owner before `hive.start` returns, so the owner ending
  normally reads as that, not as gone.
- A result from `background`, `race`, `gather` or a worker that finds its
  hive run dead or silent is tried up to 4 times on the run that replaced
  it (0.2 tried once, so a second crash lost it), under the same id, so it
  counts once.
- `waggle.log_to_stderr` (which `waggle/serve` calls too) leaves a handler
  already on stderr alone.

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
