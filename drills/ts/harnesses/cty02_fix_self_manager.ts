import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run: in a fix-and-finish drill the crash is the clue.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// "a>b c>d e" is a reports to b, c to d, e at the top.
const rows = (spec: string) =>
  spec.split(" ").filter(Boolean).map((part) => {
    const [id, managerId] = part.split(">");
    return { id, managerId: managerId ?? null };
  });

export function run(): [string, string, string][] {
  if (typeof solution.hasCycle !== "function") throw new Error("__signature_mismatch__");
  return [
    ["no employees", show(false), attempt(() => solution.hasCycle(rows("")))],
    ["a tree has no cycle", show(false), attempt(() => solution.hasCycle(rows("ceo a>ceo b>ceo c>a d>a")))],
    ["two managing each other", show(true), attempt(() => solution.hasCycle(rows("a>b b>a")))],
    ["a long cycle", show(true), attempt(() => solution.hasCycle(rows("a>b b>c c>d d>e e>a")))],
    ["a tail leading into a cycle", show(true), attempt(() => solution.hasCycle(rows("a>b b>c c>d d>c")))],
    ["a manager id that names nobody is the top", show(false), attempt(() => solution.hasCycle(rows("a>b b>ghost c>a")))],
    ["someone managing themselves under a real top", show(true), attempt(() => solution.hasCycle(rows("ceo a>ceo b>b")))],
    ["the only employee manages themselves", show(true), attempt(() => solution.hasCycle(rows("a>a")))],
    ["a self-manager reached from below", show(true), attempt(() => solution.hasCycle(rows("x>y y>y")))],
  ];
}
