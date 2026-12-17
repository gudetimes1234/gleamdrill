// Code, coloured as the web app's editor colours it: the same CodeMirror
// stream tokenizers (@codemirror/legacy-modes, and the app's own Gleam and
// Elixir modes), run headless through @lezer/highlight, each token given a
// kind the view has a colour for.
//
// Loaded once at start. Where CodeMirror can't be loaded, code is plain.

import { toList } from "../gleam.mjs";
import {
  gleamMode,
  elixirMode,
} from "../../gleamdrill/gleamdrill/platform/stream_modes.mjs";

let StreamLanguage;
let highlightTree;
let highlighter;
const specs = new Map([
  ["gleam", gleamMode],
  ["elixir", elixirMode],
]);

try {
  ({ StreamLanguage } = await import("@codemirror/language"));
  const lezer = await import("@lezer/highlight");
  highlightTree = lezer.highlightTree;
  const { tags: t } = lezer;
  // The most specific tag wins, so `def` beats `variable` for a name being
  // bound, and `builtin` for `len` or `console`.
  highlighter = lezer.tagHighlighter([
    { tag: t.comment, class: "comment" },
    { tag: [t.string, t.special(t.string), t.regexp, t.character], class: "string" },
    { tag: [t.number, t.integer, t.float], class: "number" },
    { tag: [t.bool, t.null, t.atom, t.self], class: "atom" },
    { tag: t.keyword, class: "keyword" },
    { tag: [t.typeName, t.className, t.namespace], class: "type" },
    { tag: [t.definition(t.variableName), t.function(t.variableName)], class: "def" },
    { tag: t.standard(t.variableName), class: "builtin" },
    { tag: [t.propertyName, t.attributeName], class: "property" },
    { tag: t.variableName, class: "variable" },
    { tag: t.operator, class: "operator" },
    { tag: [t.bracket, t.punctuation, t.separator], class: "bracket" },
    { tag: t.meta, class: "meta" },
  ]);
  const legacy = [
    ["python", "@codemirror/legacy-modes/mode/python", "python"],
    ["typescript", "@codemirror/legacy-modes/mode/javascript", "typescript"],
    ["go", "@codemirror/legacy-modes/mode/go", "go"],
    ["haskell", "@codemirror/legacy-modes/mode/haskell", "haskell"],
    ["ruby", "@codemirror/legacy-modes/mode/ruby", "ruby"],
  ];
  for (const [name, path, exported] of legacy) {
    try {
      specs.set(name, (await import(path))[exported]);
    } catch {}
  }
} catch {
  StreamLanguage = undefined;
}

const languages = new Map();

function languageFor(name) {
  if (!languages.has(name)) {
    const spec = specs.get(name);
    languages.set(name, spec && StreamLanguage ? StreamLanguage.define(spec) : null);
  }
  return languages.get(name);
}

// The last few texts coloured, so a frame redrawn without a change costs a
// lookup. Insertion order makes the oldest the first to go.
const cache = new Map();
const CACHE_SIZE = 32;

function plainLines(code) {
  return code.split("\n").map((line) => [[line, ""]]);
}

function tokenize(name, code) {
  const language = languageFor(name);
  if (!language) return plainLines(code);
  const marks = [];
  try {
    const tree = language.parser.parse(code);
    highlightTree(tree, highlighter, (from, to, kind) => {
      marks.push([from, to, kind]);
    });
  } catch {
    return plainLines(code);
  }
  // Runs of [text, kind] for each line, "" for text no token claims.
  const lines = [];
  let line = [];
  const push = (text, kind) => {
    const parts = text.split("\n");
    parts.forEach((part, i) => {
      if (i > 0) {
        lines.push(line);
        line = [];
      }
      if (part !== "") line.push([part, kind]);
    });
  };
  let at = 0;
  for (const [from, to, kind] of marks) {
    if (from > at) push(code.slice(at, from), "");
    push(code.slice(from, to), kind.split(" ")[0]);
    at = to;
  }
  push(code.slice(at), "");
  lines.push(line);
  return lines;
}

/// `code` in `language` ("typescript", "gleam", …; anything else is plain),
/// as its lines, each a list of `[text, kind]` runs.
export function spans(language, code) {
  const key = `${language}\u0000${code}`;
  let lines = cache.get(key);
  if (lines === undefined) {
    lines = toList(tokenize(language, code).map((runs) => toList(runs)));
    cache.set(key, lines);
    if (cache.size > CACHE_SIZE) cache.delete(cache.keys().next().value);
  }
  return lines;
}
