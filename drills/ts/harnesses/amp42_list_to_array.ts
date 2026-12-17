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

type ListNode = { val: number; next: ListNode | null };
const nodes = (vals: number[]): ListNode[] => {
  const made: ListNode[] = vals.map((val) => ({ val, next: null }));
  made.forEach((node, i) => (node.next = made[i + 1] ?? null));
  return made;
};

export function run(): [string, string, string][] {
  if (typeof solution.toArray !== "function") throw new Error("__signature_mismatch__");
  const { toArray } = solution;
  return [
    ["three nodes", show([1, 2, 3]), attempt(() => toArray(nodes([1, 2, 3])[0]))],
    ["one node", show([9]), attempt(() => toArray(nodes([9])[0]))],
    ["null is an empty list", show([]), attempt(() => toArray(null))],
    uses(/\bwhile\s*\(/, "while"),
  ];
}
