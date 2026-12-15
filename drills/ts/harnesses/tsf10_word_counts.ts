import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

export function run(): [string, string, string][] {
  if (typeof solution.wordCounts !== "function") throw new Error("__signature_mismatch__");
  const { wordCounts } = solution;
  return [
    ["an empty string", show([]), attempt(() => wordCounts(""))],
    ["no words at all", show([]), attempt(() => wordCounts("123 ... !!"))],
    ["most frequent first", show([["the", 2], ["cat", 1]]), attempt(() => wordCounts("the cat the"))],
    ["case and punctuation are ignored", show([["hi", 3]]), attempt(() => wordCounts("Hi, hi! HI."))],
    ["ties in alphabetical order", show([["a", 1], ["b", 1], ["c", 1]]), attempt(() => wordCounts("c b a"))],
    [
      "words that are also object properties",
      show([["constructor", 2], ["tostring", 1]]),
      attempt(() => wordCounts("constructor toString constructor")),
    ],
  ];
}
