import coachd/understanding.{Declined, Failed, MetAlready, Passed}
import gleam/float
import gleam/option.{None, Some}

fn d() -> understanding.Params {
  understanding.default_params()
}

fn close(a: Float, b: Float) -> Bool {
  float.absolute_value(a -. b) <. 0.000001
}

pub fn performance_test() {
  assert understanding.performance(d(), Some(1), 0) == 1.0
  assert close(understanding.performance(d(), Some(3), 1), 0.6)
  assert understanding.performance(d(), None, 0) == 0.0
  // Clamped at 0, never negative.
  assert understanding.performance(d(), Some(20), 5) == 0.0
}

pub fn evidence_test() {
  // 0.6·0.8 + 0.4·1
  assert close(understanding.evidence(d(), 8, 1.0, []), 0.88)
}

pub fn overconfidence_cap_test() {
  // Rating 10 but six runs to pass: p = 1 − 0.15·5 = 0.25,
  // e = 0.6 + 0.1 = 0.7, capped at p + 0.3 = 0.55.
  let p = understanding.performance(d(), Some(6), 0)
  assert close(p, 0.25)
  assert close(understanding.evidence(d(), 10, p, []), 0.55)
}

pub fn followup_outcomes_adjust_evidence_test() {
  // passed and met_already: e + 0.15·(1 − e)
  assert close(understanding.evidence(d(), 8, 1.0, [Passed]), 0.898)
  assert close(understanding.evidence(d(), 8, 1.0, [MetAlready]), 0.898)
  // failed: max(e − 0.05, 0.6·p)
  assert close(understanding.evidence(d(), 8, 1.0, [Failed]), 0.83)
  // ... never below 0.6·p: p = 0.7, e = 0.48 + 0.28 = 0.76 → max(.71, .42)
  assert close(understanding.evidence(d(), 8, 0.7, [Failed]), 0.71)
  // low rating, good runs: e = 0.6·0.1 + 0.4·1 = 0.46, failed → max(.41, .6)
  assert close(understanding.evidence(d(), 1, 1.0, [Failed]), 0.6)
  // declined: no change
  assert close(understanding.evidence(d(), 8, 1.0, [Declined]), 0.88)
  // in order
  assert close(understanding.evidence(d(), 8, 1.0, [Passed, Passed]), 0.9133)
}

pub fn worked_example_test() {
  // Three questions rated 8, first-run pass, no hints.
  let e =
    understanding.evidence(
      d(),
      8,
      understanding.performance(d(), Some(1), 0),
      [],
    )
  let u1 = understanding.update(d(), 0.0, e, 0)
  let h1 = understanding.next_help(d(), 10, 0.0, e, u1)
  let u2 = understanding.update(d(), u1, e, 1)
  let h2 = understanding.next_help(d(), h1, u1, e, u2)
  let u3 = understanding.update(d(), u2, e, 2)
  let h3 = understanding.next_help(d(), h2, u2, e, u3)
  assert close(u1, 0.44)
  assert close(u2, 0.66)
  assert close(u3, 0.77)
  assert [h1, h2, h3] == [8, 6, 4]
}

pub fn alpha_test() {
  assert understanding.alpha(d(), 0) == 0.5
  assert understanding.alpha(d(), 2) == 0.5
  assert understanding.alpha(d(), 3) == 0.3
}

pub fn forgetting_test() {
  // r = 1 (no card yet): nothing is forgotten.
  assert understanding.forget(0.77, 1.0) == 0.77
  assert close(understanding.forget(0.8, 0.5), 0.6)
  assert close(understanding.forget(0.8, 0.0), 0.4)
}

pub fn target_test() {
  assert understanding.target(0.0) == 10
  assert understanding.target(0.44) == 6
  assert understanding.target(0.65) == 4
  assert understanding.target(1.0) == 0
}

pub fn slow_back_off_test() {
  // A big jump in U still drops help by 2 at most.
  assert understanding.next_help(d(), 10, 0.0, 1.0, 0.9) == 8
  // Close to the target: straight to it.
  assert understanding.next_help(d(), 5, 0.55, 0.6, 0.6) == 4
}

pub fn fast_return_test() {
  // U .77 at help 4, then a failed question rated 2: e = 0.12, far below U.
  // U → .77 + .3·(.12 − .77) = .575, target 4, so help goes to 4 + 2 = 6.
  let e =
    understanding.evidence(d(), 2, understanding.performance(d(), None, 0), [])
  assert close(e, 0.12)
  let u = understanding.update(d(), 0.77, e, 3)
  assert close(u, 0.575)
  assert understanding.next_help(d(), 4, 0.77, e, u) == 6
  // Capped at 10.
  assert understanding.next_help(d(), 9, 0.5, 0.0, 0.25) == 10
  // e only 0.2 below U is not a slip: help rises to the target only.
  assert understanding.next_help(d(), 4, 0.7, 0.5, 0.64) == 4
}

pub fn session_help_test() {
  // Forgetting can raise help to the new target, never lower it.
  assert understanding.session_help(2, 0.4) == 6
  assert understanding.session_help(8, 0.9) == 8
}
