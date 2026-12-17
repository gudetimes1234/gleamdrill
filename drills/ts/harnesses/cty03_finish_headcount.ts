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

type Employee = { id: string; reports: Employee[] };
const e = (id: string, reports: Employee[] = []): Employee => ({ id, reports });

const company = () => e("ceo", [e("cto", [e("ann"), e("bob", [e("cat")])]), e("cfo", [e("dan")])]);
const chain = () => e("l0", [e("l1", [e("l2", [e("l3", [e("l4")])])])]);
const wide = () => e("lead", ["a", "b", "c", "d", "e"].map((id) => e(id)));

// The Map as an object with its keys sorted, so any visiting order matches.
const counts = (root: Employee) => {
  const map: Map<string, number> = solution.headcount(root);
  return Object.fromEntries([...map].sort(([a], [b]) => (a < b ? -1 : 1)));
};

export function run(): [string, string, string][] {
  if (typeof solution.headcount !== "function") throw new Error("__signature_mismatch__");
  return [
    ["one employee", show({ solo: 0 }), attempt(() => counts(e("solo")))],
    ["a manager and two reports", show({ a: 0, b: 0, ceo: 2 }), attempt(() => counts(e("ceo", [e("a"), e("b")])))],
    ["a wide team", show({ a: 0, b: 0, c: 0, d: 0, e: 0, lead: 5 }), attempt(() => counts(wide()))],
    ["a chain five deep", show({ l0: 4, l1: 3, l2: 2, l3: 1, l4: 0 }), attempt(() => counts(chain()))],
    ["a small company", show({ ann: 0, bob: 1, cat: 0, ceo: 6, cfo: 1, cto: 3, dan: 0 }), attempt(() => counts(company()))],
  ];
}
