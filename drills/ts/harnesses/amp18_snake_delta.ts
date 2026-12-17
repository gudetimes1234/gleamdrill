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
  if (typeof solution.step !== "function") throw new Error("__signature_mismatch__");
  const { step } = solution;
  return [
    ["up from [2, 2] is [2, 1]", show([2, 1]), attempt(() => step([2, 2], "up"))],
    ["right from [0, 0] is [1, 0]", show([1, 0]), attempt(() => step([0, 0], "right"))],
    ["left from [0, 3] goes off the board to [-1, 3]", show([-1, 3]), attempt(() => step([0, 3], "left"))],
    [
      "the head it was given is unchanged",
      show([4, 4]),
      attempt(() => {
        const head = [4, 4];
        step(head, "down");
        return head;
      }),
    ],
    uses(/(const|let)\s*\[\s*\w+\s*,\s*\w+\s*\]\s*=\s*DELTA\s*\[/, "const [dx, dy] = DELTA[dir]"),
    avoids(/DELTA\s*\[\s*\w+\s*\]\s*\[/, "DELTA[dir][0]"),
  ];
}
