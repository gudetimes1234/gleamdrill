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
  if (typeof solution.toNumbers !== "function") throw new Error("__signature_mismatch__");
  const { toNumbers } = solution;
  return [
    ["three numbers", show([0, 10, 2]), attempt(() => toNumbers(["0", "10", "2"]))],
    ["repeats all come back as 1", show([1, 1, 1]), attempt(() => toNumbers(["1", "1", "1"]))],
    ["no parts give no numbers", show([]), attempt(() => toNumbers([]))],
    uses(/\.map\s*\(\s*Number\s*\)/, "map(Number)"),
    avoids(/\bfor\s*\(/, "for loop"),
  ];
}
