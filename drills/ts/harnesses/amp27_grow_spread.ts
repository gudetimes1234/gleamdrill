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
  if (typeof solution.grow !== "function") throw new Error("__signature_mismatch__");
  const { grow } = solution;
  return [
    ["the head goes in front", show([[2, 0], [1, 0], [0, 0]]), attempt(() => grow([[1, 0], [0, 0]], [2, 0]))],
    ["an empty snake becomes just the head", show([[5, 5]]), attempt(() => grow([], [5, 5]))],
    [
      "the snake it was given is unchanged",
      show([[1, 0]]),
      attempt(() => {
        const snake = [[1, 0]];
        grow(snake, [2, 0]);
        return snake;
      }),
    ],
    uses(/\[\s*\w+\s*,\s*\.\.\.\s*\w+\s*\]/, "[head, ...snake]"),
    avoids(/\.unshift\s*\(/, "unshift"),
  ];
}
