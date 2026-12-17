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
  if (typeof solution.inBounds !== "function") throw new Error("__signature_mismatch__");
  const { inBounds } = solution;
  return [
    [
      "all four corners of a 5 by 4 board are on it",
      show([true, true, true, true]),
      attempt(() => [inBounds([0, 0], 5, 4), inBounds([4, 0], 5, 4), inBounds([0, 3], 5, 4), inBounds([4, 3], 5, 4)]),
    ],
    ["x equal to width is off the board", show(false), attempt(() => inBounds([5, 2], 5, 4))],
    ["y equal to height is off the board", show(false), attempt(() => inBounds([2, 4], 5, 4))],
    ["a negative x or y is off the board", show([false, false]), attempt(() => [inBounds([-1, 2], 5, 4), inBounds([2, -1], 5, 4)])],
    avoids(/(width|height)\s*-\s*1/, "width - 1"),
  ];
}
