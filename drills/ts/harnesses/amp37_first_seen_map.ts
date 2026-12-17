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

// The style checks read the exported code with its comments taken out. Bun
// and Sucrase reprint some syntax (`new Map()` can come back as `new Map`,
// `??` as `_nullishCoalesce(`), so the patterns allow for both.
const code = Object.values(solution)
  .filter((value) => typeof value === "function")
  .map(String)
  .join("\n")
  .replace(/\/\*[\s\S]*?\*\//g, "")
  .replace(/\/\/.*$/gm, "");
const uses = (pattern: RegExp, what: string): [string, string, string] => [
  `style: uses ${what}`,
  "yes",
  pattern.test(code) ? "yes" : "no",
];
const avoids = (pattern: RegExp, what: string): [string, string, string] => [
  `style: no ${what}`,
  "yes",
  pattern.test(code) ? "no" : "yes",
];

export function run(): [string, string, string][] {
  if (typeof solution.indexWords !== "function") throw new Error("__signature_mismatch__");
  const { indexWords } = solution;
  return [
    ["it returns a Map", show(true), attempt(() => indexWords(["a"]) instanceof Map)],
    [
      "words get indexes in first-seen order",
      show([["USA", 0], ["Mexico", 1], ["Canada", 2]]),
      attempt(() => [...indexWords(["USA", "USA", "Mexico", "Canada", "Mexico"])]),
    ],
    ["a repeated word keeps index 0", show([["a", 0]]), attempt(() => [...indexWords(["a", "a", "a"])])],
    ["no words give an empty Map", show([]), attempt(() => [...indexWords([])])],
    uses(/\bnew Map\b/, "new Map"),
  ];
}
