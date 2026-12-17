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
  if (typeof solution.buildList !== "function") throw new Error("__signature_mismatch__");
  const { buildList } = solution;
  return [
    [
      "1, 2, 3",
      show({ val: 1, next: { val: 2, next: { val: 3, next: null } } }),
      attempt(() => buildList([1, 2, 3])),
    ],
    ["one value", show({ val: 7, next: null }), attempt(() => buildList([7]))],
    ["no values give null", show(null), attempt(() => buildList([]))],
    uses(/\.reduceRight\s*\(/, ".reduceRight"),
  ];
}
