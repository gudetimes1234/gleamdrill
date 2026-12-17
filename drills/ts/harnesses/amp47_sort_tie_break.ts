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
  if (typeof solution.rank !== "function") throw new Error("__signature_mismatch__");
  const { rank } = solution;
  return [
    [
      "biggest count first, ties by id",
      show([["u1", 3], ["u2", 1], ["u3", 1]]),
      attempt(() => rank([["u3", 1], ["u1", 3], ["u2", 1]])),
    ],
    ["all tied sorts by id", show([["a", 2], ["b", 2], ["c", 2]]), attempt(() => rank([["c", 2], ["a", 2], ["b", 2]]))],
    ["no pairs", show([]), attempt(() => rank([]))],
    uses(/\|\|/, "|| for the tie-break"),
  ];
}
