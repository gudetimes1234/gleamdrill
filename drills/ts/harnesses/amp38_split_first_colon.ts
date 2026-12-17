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
  if (typeof solution.splitAtColon !== "function") throw new Error("__signature_mismatch__");
  const { splitAtColon } = solution;
  return [
    ["the dictionary and the indexes", show(["a,b", "0,1"]), attempt(() => splitAtColon("a,b:0,1"))],
    ["only the first colon splits", show(["a", "b:c"]), attempt(() => splitAtColon("a:b:c"))],
    ["no colon gives the text and \"\"", show(["abc", ""]), attempt(() => splitAtColon("abc"))],
    ["a lone colon gives two empty parts", show(["", ""]), attempt(() => splitAtColon(":"))],
    uses(/\.indexOf\s*\(/, ".indexOf"),
    uses(/\.slice\s*\(/, ".slice"),
  ];
}
