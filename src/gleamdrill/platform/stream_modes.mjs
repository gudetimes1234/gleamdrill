// Stream-mode tokenizers for the languages @codemirror/legacy-modes lacks,
// as plain specs for `StreamLanguage.define`. Shared by the web editor
// (editor_ffi.mjs) and the terminal app's highlighter
// (tui/src/gleamdrill_tui/highlight_ffi.mjs), so both colour code alike.
// No imports: the terminal loads it without CodeMirror's DOM side.

const KEYWORDS = new Set([
  "as", "assert", "auto", "case", "const", "delegate", "derive", "echo",
  "else", "fn", "if", "implement", "import", "let", "macro", "opaque",
  "panic", "pub", "test", "todo", "type", "use",
]);

export const gleamMode = {
  name: "gleam",
  token(stream) {
    if (stream.eatSpace()) return null;
    if (stream.match("//")) {
      stream.skipToEnd();
      return "comment";
    }
    if (stream.peek() === '"') {
      stream.next();
      let escaped = false;
      while (!stream.eol()) {
        const ch = stream.next();
        if (escaped) escaped = false;
        else if (ch === "\\") escaped = true;
        else if (ch === '"') break;
      }
      return "string";
    }
    if (/[0-9]/.test(stream.peek())) {
      stream.match(/^0[box][0-9a-fA-F_]+/) ||
        stream.match(/^[0-9][0-9_]*(\.[0-9_]+)?(e-?[0-9_]+)?/);
      return "number";
    }
    if (stream.match(/^[A-Z][A-Za-z0-9]*/)) return "typeName";
    if (stream.match(/^[a-z_][a-z0-9_]*/)) {
      return KEYWORDS.has(stream.current()) ? "keyword" : "variableName";
    }
    if (
      stream.match("|>") || stream.match("<>") || stream.match("->") ||
      stream.match("<-") || stream.match("..") || stream.match("<=") ||
      stream.match(">=") || stream.match("==") || stream.match("!=") ||
      stream.match("&&") || stream.match("||")
    ) {
      return "operator";
    }
    const ch = stream.next();
    if ("+-*/%=<>!&|".includes(ch)) return "operator";
    if ("()[]{}#".includes(ch)) return "bracket";
    return null;
  },
  languageData: {
    commentTokens: { line: "//" },
    closeBrackets: { brackets: ["(", "[", "{", '"'] },
  },
};

// @codemirror/legacy-modes ships no Elixir mode, and neither erlang nor ruby
// parses it acceptably (atoms, sigils and do/end all go wrong), so it gets the
// same hand-written treatment as Gleam above.
const ELIXIR_KEYWORDS = new Set([
  "after", "and", "case", "catch", "cond", "def", "defdelegate", "defexception",
  "defguard", "defimpl", "defmacro", "defmodule", "defp", "defprotocol",
  "defstruct", "do", "else", "end", "fn", "for", "if", "import", "in", "not",
  "or", "quote", "raise", "receive", "require", "rescue", "try", "unless",
  "unquote", "use", "when", "with",
]);

const ELIXIR_CONSTANTS = new Set(["true", "false", "nil"]);

export const elixirMode = {
  name: "elixir",
  token(stream) {
    if (stream.eatSpace()) return null;
    if (stream.match("#")) {
      stream.skipToEnd();
      return "comment";
    }
    // Heredocs are highlighted a line at a time; treating the opener as a plain
    // string is close enough for read-only drill code.
    if (stream.match('"""') || stream.match("'''")) {
      stream.skipToEnd();
      return "string";
    }
    if (stream.peek() === '"' || stream.peek() === "'") {
      const quote = stream.next();
      let escaped = false;
      while (!stream.eol()) {
        const ch = stream.next();
        if (escaped) escaped = false;
        else if (ch === "\\") escaped = true;
        else if (ch === quote) break;
      }
      return "string";
    }
    // Sigils: ~r/.../, ~s|...|, ~w[...] and friends.
    if (stream.match(/^~[a-zA-Z]/)) {
      const open = stream.next();
      const close = { "(": ")", "[": "]", "{": "}", "<": ">" }[open] ?? open;
      while (!stream.eol() && stream.next() !== close);
      stream.match(/^[a-z]*/);
      return "string";
    }
    // Module attributes (@moduledoc, @alphabet) and the pin operator.
    if (stream.match(/^[@^][a-z_][A-Za-z0-9_]*/)) return "variableName";
    if (stream.match(/^:"[^"]*"/) || stream.match(/^:[a-zA-Z_][A-Za-z0-9_]*[?!]?/)) {
      return "atom";
    }
    if (/[0-9]/.test(stream.peek())) {
      stream.match(/^0[box][0-9a-fA-F_]+/) ||
        stream.match(/^[0-9][0-9_]*(\.[0-9_]+)?(e-?[0-9_]+)?/);
      return "number";
    }
    if (stream.match(/^[A-Z][A-Za-z0-9_]*/)) return "typeName";
    if (stream.match(/^[a-z_][A-Za-z0-9_]*[?!]?/)) {
      const word = stream.current();
      if (ELIXIR_KEYWORDS.has(word)) return "keyword";
      if (ELIXIR_CONSTANTS.has(word)) return "atom";
      return "variableName";
    }
    if (
      stream.match("|>") || stream.match("<>") || stream.match("->") ||
      stream.match("<-") || stream.match("=>") || stream.match("..") ||
      stream.match("<=") || stream.match(">=") || stream.match("===") ||
      stream.match("==") || stream.match("!=") || stream.match("&&") ||
      stream.match("||")
    ) {
      return "operator";
    }
    const ch = stream.next();
    if ("+-*/%=<>!&|".includes(ch)) return "operator";
    if ("()[]{}".includes(ch)) return "bracket";
    return null;
  },
  languageData: {
    commentTokens: { line: "#" },
    closeBrackets: { brackets: ["(", "[", "{", '"'] },
  },
};
