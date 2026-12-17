//// Choosing a follow-up for an `offer_followup` request.
////
//// v1 (M2) answers at once with the first eligible id, `source: "default"`.
////
//// M3 adds the judge: `claude -p --model sonnet` (or `GLEAMDRILL_JUDGE_CMD`)
//// run through `waggle.background` on the concept's run, so the daemon keeps
//// reading stdin while it thinks. Its answer is accepted only if it lands
//// within `judge_limit_ms`, `pick` is one of `eligible`, and `ask` is at most
//// `ask_limit` characters (`accept` below); otherwise `default` answers. The
//// judge's note goes into the log as a `judge_said` event.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Variant {
  Variant(label: String, complexity: String)
}

pub type Request {
  Request(
    req: Option(String),
    concept: String,
    stem: String,
    eligible: List(String),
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

/// How long the judge may take (M3).
pub const judge_limit_ms = 15_000

/// The longest `ask` the judge may write (M3).
pub const ask_limit = 200

/// The first eligible follow-up, in file order; the TUI words it itself.
pub fn default(request: Request) -> Reply {
  Reply(
    req: request.req,
    pick: list.first(request.eligible) |> option.from_result,
    ask: None,
    source: Default,
  )
}

/// Whether a judge's answer may be used (M3): it picks an eligible id (or
/// nothing) and its `ask` fits.
pub fn accept(
  request: Request,
  pick: Option(String),
  ask: Option(String),
) -> Bool {
  let pick_ok = case pick {
    None -> True
    Some(id) -> list.contains(request.eligible, id)
  }
  let ask_ok = case ask {
    None -> True
    Some(text) -> string.length(text) <= ask_limit
  }
  pick_ok && ask_ok
}
