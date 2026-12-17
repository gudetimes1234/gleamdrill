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
  if (typeof solution.withDir !== "function") throw new Error("__signature_mismatch__");
  const { withDir } = solution;
  return [
    [
      "dir changes and the rest is kept",
      show({ width: 5, height: 4, snake: [[1, 1]], dir: "up", food: [], status: "alive" }),
      attempt(() => withDir({ width: 5, height: 4, snake: [[1, 1]], dir: "right", food: [], status: "alive" }, "up")),
    ],
    [
      "a field the starter forgets is kept",
      show(7),
      attempt(() => withDir({ width: 5, height: 4, snake: [], dir: "right", food: [], status: "alive", score: 7 }, "up").score),
    ],
    [
      "the game it was given is unchanged",
      show("right"),
      attempt(() => {
        const game = { width: 5, height: 4, snake: [[1, 1]], dir: "right", food: [], status: "alive" };
        withDir(game, "up");
        return game.dir;
      }),
    ],
    uses(/\{\s*\.\.\.\s*\w+\s*,/, "{ ...game, dir }"),
    avoids(/\.width\b/, "copying fields by name"),
  ];
}
