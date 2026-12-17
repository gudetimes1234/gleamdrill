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

// The Map as an object, keys in the Map's own order.
const reportsOf = (spec: string) => Object.fromEntries(solution.reportsByManager(rows(spec)));

export function run(): [string, string, string][] {
  if (typeof solution.reportsByManager !== "function") throw new Error("__signature_mismatch__");
  return [
    ["no employees", show({}), attempt(() => reportsOf(""))],
    ["one employee at the top", show({ solo: [] }), attempt(() => reportsOf("solo"))],
    ["a small company", show({ ceo: ["a", "b"], a: ["c"], b: [], c: [] }), attempt(() => reportsOf("ceo a>ceo b>ceo c>a"))],
    ["reports in list order, even before their manager", show({ c: [], a: ["c"], ceo: ["a", "b"], b: [] }), attempt(() => reportsOf("c>a a>ceo ceo b>ceo"))],
    ["a manager id that names nobody is the top", show({ a: ["b"], b: [] }), attempt(() => reportsOf("a>ghost b>a"))],
    ["someone who manages themselves is their own report", show({ a: ["a", "b"], b: [] }), attempt(() => reportsOf("a>a b>a"))],
    ["a chain five deep", show({ e: [], d: ["e"], c: ["d"], b: ["c"], a: ["b"] }), attempt(() => reportsOf("e>d d>c c>b b>a a"))],
  ];
}
