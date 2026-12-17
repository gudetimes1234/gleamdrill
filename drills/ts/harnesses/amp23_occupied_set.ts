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
  if (typeof solution.occupied !== "function") throw new Error("__signature_mismatch__");
  const { occupied } = solution;
  return [
    ["it returns a Set", show(true), attempt(() => occupied([[0, 0]]) instanceof Set)],
    ["three cells give three keys", show(["0,2", "1,2", "2,2"]), attempt(() => [...occupied([[2, 2], [1, 2], [0, 2]])].sort())],
    ["an empty snake gives an empty Set", show([]), attempt(() => [...occupied([])])],
    uses(/new Set\s*\(\s*\w+\s*\.\s*map\s*\(/, "new Set(snake.map(...))"),
  ];
}
