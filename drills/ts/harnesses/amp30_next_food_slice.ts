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
  if (typeof solution.nextFood !== "function") throw new Error("__signature_mismatch__");
  const { nextFood } = solution;
  return [
    ["the first food goes", show([[2, 2], [3, 3]]), attempt(() => nextFood([[1, 1], [2, 2], [3, 3]]))],
    ["the last food leaves an empty queue", show([]), attempt(() => nextFood([[1, 1]]))],
    ["an empty queue stays empty", show([]), attempt(() => nextFood([]))],
    [
      "the queue it was given is unchanged",
      show([[1, 1], [2, 2]]),
      attempt(() => {
        const food = [[1, 1], [2, 2]];
        nextFood(food);
        return food;
      }),
    ],
    uses(/\.slice\s*\(\s*1\s*\)/, "slice(1)"),
    avoids(/\.shift\s*\(/, "shift"),
  ];
}
