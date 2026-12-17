//// An `offer_followup` request and its answer.
////
//// The default answer is the first eligible follow-up, `source: "default"`.
//// The judge (`coachd/judge`) may answer instead, `source: "judge"`, if its
//// reply passes `accept` within the time limit.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Variant {
  Variant(label: String, complexity: String)
}

/// A follow-up the TUI may offer. Protocol v1 sends bare ids (`kind` and
/// `ask` are then empty); v1.1 sends `{id, kind, ask}`.
pub type Eligible {
  Eligible(id: String, kind: String, ask: String)
}

pub type Request {
  Request(
    req: Option(String),
    concept: String,
    stem: String,
    eligible: List(Eligible),
    code: String,
    variants: List(Variant),
    help: Int,
    score: Float,
  )
}

pub type Source {
  Default
  Judge
}

pub type Reply {
  Reply(
    req: Option(String),
    pick: Option(String),
    ask: Option(String),
    source: Source,
  )
}

/// How long the judge may take, unless `GLEAMDRILL_JUDGE_TIMEOUT_MS` says.
pub const judge_limit_ms = 15_000

/// The longest `ask` the judge may write.
pub const ask_limit = 200

pub fn ids(request: Request) -> List(String) {
  list.map(request.eligible, fn(e) { e.id })
}

/// The first eligible follow-up, in file order; the TUI words it itself.
pub fn default(request: Request) -> Reply {
  Reply(
    req: request.req,
    pick: list.first(ids(request)) |> option.from_result,
    ask: None,
    source: Default,
  )
}

/// Whether a judge's answer may be used: it picks an eligible id (or
/// nothing) and its `ask` fits.
pub fn accept(
  request: Request,
  pick: Option(String),
  ask: Option(String),
) -> Bool {
  let pick_ok = case pick {
    None -> True
    Some(id) -> list.contains(ids(request), id)
  }
  let ask_ok = case ask {
    None -> True
    Some(text) -> string.length(text) <= ask_limit
  }
  pick_ok && ask_ok
}
