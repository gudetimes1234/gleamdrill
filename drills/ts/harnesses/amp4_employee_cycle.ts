import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// "a>b c>d e" is a reports to b, c to d, e at the top.
const rows = (spec: string): solution.Row[] =>
  spec.split(" ").filter(Boolean).map((part) => {
    const [id, managerId] = part.split(">");
    return { id, managerId: managerId ?? null };
  });

export function run(): [string, string, string][] {
  if (typeof solution.findCycle !== "function") throw new Error("__signature_mismatch__");
  const find = (spec: string) => () => solution.findCycle(rows(spec));
  return [
    ["no employees", show(null), attempt(find(""))],
    ["a tree has no cycle", show(null), attempt(find("ceo a>ceo b>ceo c>a d>a"))],
    ["one employee at the top", show(null), attempt(find("solo"))],
    ["managing yourself", show(["a", "a"]), attempt(find("ceo a>a"))],
    ["two managing each other", show(["a", "b", "a"]), attempt(find("a>b b>a"))],
    ["a long cycle", show(["a", "b", "c", "d", "e", "a"]), attempt(find("a>b b>c c>d d>e e>a"))],
    ["the tail leading in is not part of it", show(["c", "d", "c"]), attempt(find("a>b b>c c>d d>c"))],
    ["two components, the cycle in the second", show(["x", "y", "z", "x"]), attempt(find("ceo a>ceo b>a x>y y>z z>x"))],
    ["two cycles: the first in list order wins", show(["p", "q", "p"]), attempt(find("p>q q>p m>n n>m"))],
    ["a manager id that names nobody is the top", show(null), attempt(find("a>b b>ghost c>a"))],
    ["found from a later start, listed in walking order", show(["c", "a", "b", "c"]), attempt(find("top c>a a>b b>c"))],
  ];
}
