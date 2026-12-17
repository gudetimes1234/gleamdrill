//// Code in colour: each line of a drill's code as runs of text, each run
//// with the kind of token it is, from the same tokenizers the web app's
//// editor uses (`highlight_ffi.mjs`). The view picks the colours.

import gleam/list
import gleamdrill/content/problem.{type Language}

pub type Kind {
  /// Whitespace, and whatever no token claims.
  Plain
  Keyword
  Str
  Comment
  Number
  /// `True`, `None`, `nil`, `:ok`, `self`.
  Atom
  TypeName
  /// A name being bound: `def f`, `const x`, `fn f`.
  Def
  Builtin
  Property
  Variable
  Operator
  Bracket
  Meta
}

@external(javascript, "./highlight_ffi.mjs", "spans")
fn spans_ffi(language: String, code: String) -> List(List(#(String, String)))

/// `code`'s lines, each as runs of text and kind. Every character of the
/// code is in exactly one run; a language with no tokenizer is all `Plain`.
pub fn lines(language: Language, code: String) -> List(List(#(String, Kind))) {
  spans_ffi(name(language), code)
  |> list.map(fn(runs) {
    list.map(runs, fn(run) {
      let #(text, kind) = run
      #(text, kind_of(kind))
    })
  })
}

fn name(language: Language) -> String {
  case language {
    problem.Python -> "python"
    problem.TypeScript -> "typescript"
    problem.Gleam -> "gleam"
    problem.Go -> "go"
    problem.Elixir -> "elixir"
    problem.Haskell -> "haskell"
    problem.Ruby -> "ruby"
    problem.Concept | problem.Board -> ""
  }
}

fn kind_of(class: String) -> Kind {
  case class {
    "keyword" -> Keyword
    "string" -> Str
    "comment" -> Comment
    "number" -> Number
    "atom" -> Atom
    "type" -> TypeName
    "def" -> Def
    "builtin" -> Builtin
    "property" -> Property
    "variable" -> Variable
    "operator" -> Operator
    "bracket" -> Bracket
    "meta" -> Meta
    _ -> Plain
  }
}
