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
  if (typeof solution.isFree !== "function") throw new Error("__signature_mismatch__");
  const { isFree } = solution;
  return [
    ["a cell nobody covers is free", show(true), attempt(() => isFree(new Set(["0,0", "1,0"]), [2, 0]))],
    ["a covered cell is not free", show(false), attempt(() => isFree(new Set(["0,0", "1,0"]), [1, 0]))],
    ["every cell is free on an empty board", show(true), attempt(() => isFree(new Set(), [0, 0]))],
    ["[1, 12] is free when only \"11,2\" is taken", show(true), attempt(() => isFree(new Set(["11,2"]), [1, 12]))],
    uses(/\.has\s*\(/, ".has"),
  ];
}
