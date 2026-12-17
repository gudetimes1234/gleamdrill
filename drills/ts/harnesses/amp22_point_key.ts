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
  if (typeof solution.pointKey !== "function") throw new Error("__signature_mismatch__");
  const { pointKey } = solution;
  return [
    ["[3, 4] is \"3,4\"", show("3,4"), attempt(() => pointKey([3, 4]))],
    ["[0, 0] is \"0,0\"", show("0,0"), attempt(() => pointKey([0, 0]))],
    ["a negative x keeps its sign", show("-1,10"), attempt(() => pointKey([-1, 10]))],
    ["[1, 12] and [11, 2] get different keys", show(["1,12", "11,2"]), attempt(() => [pointKey([1, 12]), pointKey([11, 2])])],
    uses(/`[^`]*\$\{/, "a template literal"),
    avoids(/\+/, "+"),
  ];
}
