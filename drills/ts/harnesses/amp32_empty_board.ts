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
  if (typeof solution.emptyBoard !== "function") throw new Error("__signature_mismatch__");
  const { emptyBoard } = solution;
  return [
    ["a 3 by 2 board", show([[".", ".", "."], [".", ".", "."]]), attempt(() => emptyBoard(3, 2))],
    ["a 1 by 1 board", show([["."]]), attempt(() => emptyBoard(1, 1))],
    ["no rows when height is 0", show([]), attempt(() => emptyBoard(3, 0))],
    [
      "painting one cell leaves the other rows alone",
      show("."),
      attempt(() => {
        const grid = emptyBoard(2, 2);
        grid[0][0] = "H";
        return grid[1][0];
      }),
    ],
    uses(/Array\.from\s*\(\s*\{\s*length\s*:/, "Array.from({ length })"),
  ];
}
