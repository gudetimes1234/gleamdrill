//// The understanding score `U` and the help level, as pure functions (§3 of
//// the coach plan). Nothing here reads a clock or a file: `state.apply` calls
//// these while folding events, and a replay must give the same numbers.
////
//// Worked example: a new concept, three questions rated 8, each passing on
//// the first run with no hints. `e` is 0.88 each time, so U goes
//// .44 → .66 → .77 and help goes 10 → 8 → 6 → 4.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}

/// What happened to one follow-up offered (or met) on a question.
pub type Outcome {
  MetAlready
  Passed
  Failed
  Declined
}

/// Help level for a concept with no history.
pub const new_help = 10

/// The formula's numbers. `state.apply` uses `default_params()`; `coachd
/// tune` replays logs with other ones to see where score and help would
/// have ended.
pub type Params {
  Params(
    /// Performance lost per run before the passing one.
    run_cost: Float,
    /// Performance lost per asked hint.
    hint_cost: Float,
    /// Evidence: the weight of the self-rating (0..1)...
    rating_weight: Float,
    /// ... and of performance.
    performance_weight: Float,
    /// Evidence is capped at `p + cap`.
    cap: Float,
    /// The learning rate for a concept's first `fast_questions` questions...
    alpha_fast: Float,
    /// ... and after them.
    alpha_slow: Float,
    fast_questions: Int,
    /// A passed (or met already) follow-up: `e + followup_gain·(1 − e)`.
    followup_gain: Float,
    /// A failed follow-up: `max(e − followup_loss, followup_floor·p)`.
    followup_loss: Float,
    followup_floor: Float,
    /// Help backs off toward the target by at most this a question.
    help_max_drop: Int,
    /// After a slip, help returns to at least target + this.
    fast_return: Int,
    /// A slip: `e` more than this below U before the update.
    slip: Float,
  )
}

/// The numbers of §3 of the coach plan.
pub fn default_params() -> Params {
  Params(
    run_cost: 0.15,
    hint_cost: 0.1,
    rating_weight: 0.6,
    performance_weight: 0.4,
    cap: 0.3,
    alpha_fast: 0.5,
    alpha_slow: 0.3,
    fast_questions: 3,
    followup_gain: 0.15,
    followup_loss: 0.05,
    followup_floor: 0.6,
    help_max_drop: 2,
    fast_return: 2,
    slip: 0.2,
  )
}

/// Performance on one question, 0..1. `runs_to_pass` is `None` when
/// the question never passed, which scores 0.
pub fn performance(
  params: Params,
  runs_to_pass: Option(Int),
  asked_hints: Int,
) -> Float {
  case runs_to_pass {
    None -> 0.0
    Some(runs) -> {
      let runs = int.to_float(int.max(runs, 1) - 1)
      let hints = int.to_float(int.max(asked_hints, 0))
      clamp01(1.0 -. params.run_cost *. runs -. params.hint_cost *. hints)
    }
  }
}

/// Evidence of understanding from one question, 0..1: the self-rating (0..10)
/// blended with performance, capped at `p + cap` so a confident rating can't
/// outrun the runs, then adjusted by each follow-up outcome in order.
pub fn evidence(
  params: Params,
  rating: Int,
  p: Float,
  outcomes: List(Outcome),
) -> Float {
  let rating = int.clamp(rating, 0, 10)
  let e =
    params.rating_weight
    *. { int.to_float(rating) /. 10.0 }
    +. params.performance_weight
    *. p
  let e = float.min(e, p +. params.cap)
  let e =
    list.fold(outcomes, e, fn(e, outcome) {
      case outcome {
        Passed | MetAlready -> e +. params.followup_gain *. { 1.0 -. e }
        Failed ->
          float.max(e -. params.followup_loss, params.followup_floor *. p)
        Declined -> e
      }
    })
  clamp01(e)
}

/// The learning rate for the next question, given how many rated questions
/// the concept has had before it.
pub fn alpha(params: Params, questions_before: Int) -> Float {
  case questions_before < params.fast_questions {
    True -> params.alpha_fast
    False -> params.alpha_slow
  }
}

/// `U ← U + α·(e − U)`.
pub fn update(
  params: Params,
  u: Float,
  e: Float,
  questions_before: Int,
) -> Float {
  clamp01(u +. alpha(params, questions_before) *. { e -. u })
}

/// Forgetting, applied once at session start: `U·(0.5 + 0.5·r)`, where `r` is
/// the concept card's FSRS retrievability (1.0 when there is no card yet).
pub fn forget(u: Float, r: Float) -> Float {
  u *. { 0.5 +. 0.5 *. clamp01(r) }
}

/// The help level the score asks for: `round(10·(1 − U))`.
pub fn target(u: Float) -> Int {
  // The nudge keeps a value like 3.4999999999 (meant as 3.5) rounding up.
  let help = float.round(10.0 *. { 1.0 -. clamp01(u) } +. 1.0e-9)
  int.clamp(help, 0, 10)
}

/// The help level after a finished question.
///
/// - A slip (the question's `e` more than `slip` (0.2) below `U` *before*
///   the update) brings help back at once to at least target +
///   `fast_return` (2), capped at 10.
/// - Otherwise help backs off toward the target by at most `help_max_drop`
///   (2) a question, and rises to the target straight away if the target is
///   above it.
pub fn next_help(
  params: Params,
  help: Int,
  u_before: Float,
  e: Float,
  u_after: Float,
) -> Int {
  let goal = target(u_after)
  case e <. u_before -. params.slip {
    True -> int.min(10, int.max(help, goal + params.fast_return))
    False ->
      case goal < help {
        True -> int.max(goal, help - params.help_max_drop)
        False -> goal
      }
  }
}

/// The help level at session start, after forgetting: never below what the
/// decayed score asks for.
pub fn session_help(help: Int, u_after_forgetting: Float) -> Int {
  int.min(10, int.max(help, target(u_after_forgetting)))
}

fn clamp01(x: Float) -> Float {
  float.clamp(x, 0.0, 1.0)
}
