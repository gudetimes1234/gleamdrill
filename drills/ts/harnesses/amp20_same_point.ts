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
  if (typeof solution.samePoint !== "function") throw new Error("__signature_mismatch__");
  const { samePoint } = solution;
  return [
    ["two copies of [1, 2] are the same point", show(true), attempt(() => samePoint([1, 2], [1, 2]))],
    ["a different y is a different point", show(false), attempt(() => samePoint([1, 2], [1, 3]))],
    ["[1, 2] and [2, 1] are different points", show(false), attempt(() => samePoint([1, 2], [2, 1]))],
    [
      "the same array is the same point",
      show(true),
      attempt(() => {
        const p = [4, 4];
        return samePoint(p, p);
      }),
    ],
    avoids(/\ba\s*===\s*b\b/, "a === b"),
  ];
}
