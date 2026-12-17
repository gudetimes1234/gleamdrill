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
  if (typeof solution.follow !== "function") throw new Error("__signature_mismatch__");
  const { follow } = solution;
  return [
    ["no moves stay at the start", show([1, 1]), attempt(() => follow([1, 1], ""))],
    ["RRD from [0, 0] ends at [2, 1]", show([2, 1]), attempt(() => follow([0, 0], "RRD"))],
    ["UL from [1, 1] ends at [0, 0]", show([0, 0]), attempt(() => follow([1, 1], "UL"))],
    [
      "the start it was given is unchanged",
      show([0, 0]),
      attempt(() => {
        const start = [0, 0];
        follow(start, "RR");
        return start;
      }),
    ],
    uses(/for\s*\(\s*(const|let)\s+\w+\s+of\b/, "for...of"),
    avoids(/for\s*\(\s*let\s+\w+\s*=/, "counting loop"),
  ];
}
