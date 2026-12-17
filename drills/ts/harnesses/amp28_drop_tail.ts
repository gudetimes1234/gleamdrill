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
  if (typeof solution.dropTail !== "function") throw new Error("__signature_mismatch__");
  const { dropTail } = solution;
  return [
    ["three cells become the first two", show([[2, 0], [1, 0]]), attempt(() => dropTail([[2, 0], [1, 0], [0, 0]]))],
    ["one cell becomes none", show([]), attempt(() => dropTail([[0, 0]]))],
    ["an empty snake stays empty", show([]), attempt(() => dropTail([]))],
    [
      "the snake it was given is unchanged",
      show([[1, 0], [0, 0]]),
      attempt(() => {
        const snake = [[1, 0], [0, 0]];
        dropTail(snake);
        return snake;
      }),
    ],
    uses(/\.slice\s*\(\s*0\s*,\s*-\s*1\s*\)/, "slice(0, -1)"),
    avoids(/\bfor\s*\(|\bwhile\s*\(|\.pop\s*\(/, "loop or pop"),
  ];
}
