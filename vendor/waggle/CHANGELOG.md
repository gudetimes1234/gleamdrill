# Changelog

## 0.3.0 (in progress)

Shaped by the first app on waggle, coachd, which had built each of these by
hand. Breaking: 0.2.0 was never published. Each change below says how to
move code from 0.2.

### Events in an envelope, and built-in dedupe

- A log keeps `Logged(id, at, n, event)`. The run stamps `at` (ms, system
  time) and `n` (place in the log) when it writes the event; a replay reads
  them back, so `apply` stays pure. Migrate: drop hand-made `at` fields and
  `now_ms()` stamping; use `waggle.start_logged` / `hive.new_logged` for an
  `apply` that needs `at` or `id`.
- A run drops an event whose id it already has, before writing it, and
  answers `Ok` with its state. The ids come back on replay, so this holds
  across restarts; a dropped event doesn't bump `n` or reach followers.
  Migrate: remove `seen` sets from states and `applied` counters used to spot
  repeats.
- `waggle.append_with_id(run, id, event, timeout)` appends under your own id;
  `waggle.new_id()` makes one (26 characters, unique, sortable).
  `append`/`append_confirmed` use a new id each.
- `hive.append` retries (3 more tries unless `hive.append_retries`) on a run
  that died or didn't answer, under the same id, so it can't count twice.
  `hive.append_with(hive, id, event, event_id:, retries:, timeout:)` takes
  your own event id, so a client that resends is safe across restarts too.

### Logs and codecs

- `Log` is opaque. Read with `waggle.read(log)`, which returns
  `Result(List(Logged(e)), LogError)`; `waggle.read_contents` adds the entries
  it skipped. Build your own with `waggle.new_log(read:, write:)`; `write`
  returns a `Result`, and a refused write is `LogFailed(_)` for the append,
  with the event not applied (0.2 crashed the run). Migrate: `log.read()`
  becomes `waggle.read(log)`; `waggle.Log(read:, write:)` becomes
  `waggle.new_log(..)`.
- `disk` files are now checksummed frames holding the envelope. Reading never
  crashes: a write cut short at the end is left out, damaged bytes are skipped
  and reading resumes at the next good frame. Reading while a run writes is
  safe.
- Codecs: `disk.logs_with(dir, codec)` and `disk.log_with(path, codec)`, with
  `disk.terms()` (the default, Erlang terms), `disk.json(encode, decoder)`
  (gleam_json is now a dependency) or `disk.codec(encode:, decode:)`. An entry
  the codec can't decode is skipped and its id still counts
  (`disk.on_unknown(codec, disk.Skip)`, the default) or fails the read
  (`disk.Fail`). Migrate: an app that stored JSON text as its event type can
  store the event type itself with `disk.json`.
- 0.2 log files still read. Their frames have no envelope; with `terms()` and
  an unchanged event type they read as they are, with `id` `""`, `at` 0 and
  `n` their place in the file. With any other codec, or a changed type,
  `disk.legacy(codec, upgrade)` says how to turn each old event into a new one,
  with its id and time if it had them; 0.2 events written twice then count
  once. A 0.3 run can append to a 0.2 file. Migrate: nothing for `terms()`
  apps; apps that switch codec add `disk.legacy`.
- `disk.ids(dir)`, `disk.path(dir, id)` and `disk.id_of(file)` list and
  locate the logs `disk.logs` makes.
- `hive.events(hive, id)` reads an id's log without waking its run.
- `waggle.fold`, `waggle.steps` (and `_logged` versions) fold any list of
  events the way a run does, repeats skipped. `history`, `state_at` and
  `fork` return `Result`s; `state_at` counts by `n`. Migrate: a fake `Log`
  built to call `history` on a list becomes `waggle.steps(events, ..)`.

### Work you can stop and await

- `background`, `race`, `gather` and their `_with` versions return a `Work`,
  not a `Pid`. `waggle.stop(work)` and `waggle.stop_all(works)` stop it and
  wait for its cleanups; `waggle.await(work, timeout)` waits until it is over
  (its result or failure event is in the state by then). Migrate: keep the
  `Work` instead of the pid; replace hand-rolled monitors and kill-as-a-last-
  resort with `stop`.
- One failure type per kind, so `on_failure` has no unreachable arms:
  `BackgroundFailure` (`TimedOut`, `Crashed`), `RaceFailure` (`RaceTimedOut`,
  `NoneAccepted`), `BranchFailure` (`BranchTimedOut`, `BranchCrashed`).
  `Ending` and `Cancelled` are gone (stopped work appends nothing). Migrate:
  match the kind's own type in `on_failure`.
- `gather_with(run, branches, done, options)`: a timeout for the whole
  gather; branches still running then append their `on_failure` event with
  `BranchTimedOut`, and `done` comes last.
- `race` has no 60 s limit any more. Migrate: `race_with(.., options() |>
  timeout(60_000))` to keep it.
- `hive.cancel(hive, id)` stops all work for an id, including work started by
  an earlier run of it, and waits for the cleanups. `hive.stop(hive)` stops
  all work, waits, and stops the hive. Migrate: drop lists of watcher pids
  and copies of waggle's stop message.
- A hive run that replaces a crashed one takes over the work its id left
  running: it doesn't stop for idleness while that work is busy, and
  `waggle.cancel` on it reaches that work too.
- A result (and an emitted event, below) that finds its hive run dead or
  silent is tried up to 4 times on the run that replaced it, under the same
  id.

### Workers: work that takes messages

What a chat with a model CLI needed, and what coachd had built around 0.2's
`background_with`:

- `waggle.start_worker(run, fn(inbox, emit) -> event, options)` returns a
  `Worker(msg)`. `waggle.send(worker, msg)` (or `process.send` to
  `waggle.inbox(worker)`) reaches the work's inbox, a subject it owns and can
  select on. Migrate: drop the subject a work function handed back through a
  closure.
- `emit(event)` inside a worker appends an event before the work ends,
  confirmed and under an id of its own, retried on the run that replaced a
  crashed one. Its final result comes after its last emit. Migrate: replace
  `hive.append` calls made from inside work with `emit`.
- `waggle.work(worker)` is the worker as `Work`: `waggle.stop` stops that one
  worker and nothing else. The `Worker` keeps working after its run is
  replaced. Migrate: drop hand-sent stop messages and per-worker watcher
  bookkeeping.
- `waggle.reply_timeout(options, ms)`: once a message is sent, the worker must
  emit (or finish) within `ms`, or it is killed and `on_failure` gets the new
  `ReplyTimedOut`. `timeout` still limits the whole life. Migrate: an
  `on_failure` that matches every `BackgroundFailure` gains a
  `ReplyTimedOut` arm (`waggle.TimedOut | waggle.ReplyTimedOut -> ..` keeps
  the old meaning).

### Projections

- `hive.project(hive, ids:, init:, handle: fn(acc, id, Logged(e), state) ->
  acc)` folds every event of every id into one value: it reads the logs `ids`
  lists on start (without waking runs), then follows every run, including
  ones woken later for new ids. Each event is handled once per id, in log
  order, across crashes, restarts and idle stops: when a crashed run is
  replaced, the events it applied but never sent are read from the log.
- `hive.caught_up(projection, timeout)` waits until every event applied
  before the call is handled, and returns the value: a flush.
  `hive.stop_projection` stops one.
- Migrate: a process that subscribed to each id, tracked `n` per id,
  deduplicated, and read the log after a `Current` becomes a projection; a
  start-up fold over every log becomes its first read.

### New modules

- `waggle/command`: run a program once (`command.new(program, args) |>
  command.cwd |> command.stdin(FromString | FromFile | Closed) |>
  command.timeout |> command.run`), with stdout and stderr collected apart.
  Arguments never pass through a shell. On timeout, cancel or the caller's
  death, the program's whole tree and its process group are killed; inside
  work this is registered with `defer_cleanup`. `command.temp_dir()` and
  `with_temp_dir` make folders removed with the work or process that made
  them. Migrate: drop hand-built port code, `sh -c 'exec ... 0<file'`
  tricks, and double folder cleanups.
- `waggle/process`: a long-lived program spoken to in lines. `start` (PATH
  lookup, args, cwd, env, stderr inherited, merged, to a file or discarded),
  `send_line` (`False` once it is gone), `Line` and `Exited` messages to the
  owner (`receive`, or `select` into a selector; long lines arrive joined),
  and `stop`, which kills the program, its tree and its process group. A
  relay owns the port, so the owner dying no longer closes the program's
  stdin before the kill; inside work, `stop` is registered with
  `defer_cleanup`. Migrate: replace hand-built child modules and their
  `select_other` classifiers.
- `waggle/serve`: a line server over stdin and stdout (`serve.new(state,
  handle) |> serve.ready(line) |> serve.on_stop(f) |> serve.run`): UTF-8,
  OTP's reports on stderr, a reader process for stdin, end of input as a
  stop with flush, crash reports to stderr and exit code 70.
- `waggle/testing`: `temp_dir(name)` unique across VMs, `kill_and_wait`,
  `eventually`, `chaos`/`stop_chaos`, `os_processes_matching` and
  `os_process_alive`.
- `waggle.log_to_stderr` (which `serve` calls too) leaves a handler already
  on stderr alone.

### One error type, and a tidier API

- `RunError` is the error for `start`, `start_log(s)`, `wake`, `append`,
  `get`, `subscribe` and `hive.start`: `RunDown`, `NoReply`, `StartFailed`,
  `LogFailed(LogError)`, `HiveStopped`. `actor.StartError` no longer appears;
  `NotStarted` is gone. `waggle.describe_error` turns one into a sentence.
  Migrate: match the new variants; `NotStarted(_)` is `HiveStopped`,
  `StartFailed(_)` or `NoReply` (a wake that timed out).
- `waggle.snapshot` returns `Result(state, RunError)` (5 s) instead of
  panicking. Migrate: `waggle.snapshot(run)` becomes
  `let assert Ok(state) = waggle.snapshot(run)` or a `case`.
- One update type: `Step` and `waggle.subscribe` are gone; `follow` and
  `hive.subscribe` send `Applied(logged:, state:)` (the event in its
  envelope, `logged.n` its place) and `Current(n:, state:)`. Migrate:
  `Applied(n:, event:, state:)` becomes `Applied(Logged(n:, event:, ..),
  state:)`; `waggle.subscribe(run)` becomes `waggle.follow(run, timeout)`.
- `waggle.follow_into(run, subject, timeout)` and `waggle.unfollow` are
  public: one subject can follow many runs.
- `waggle.id(run)` (the hive id it was woken for) and `waggle.n(run)`.
- Hive timeouts on the config: `wake_timeout`, `append_timeout`,
  `get_timeout`, and `append_retries`.
- The functions only `waggle/hive` uses are gone from `waggle` (moved behind
  `waggle/internal`), except one `@internal` entry point.

The version in `gleam.toml` is still 0.2.0; it moves to 0.3.0 with the docs
wave.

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
