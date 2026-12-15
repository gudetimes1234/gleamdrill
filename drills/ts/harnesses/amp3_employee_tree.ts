import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

type Employee = solution.Employee;
type V = solution.Violation;
const sorted = (vs: V[]) => [...vs].sort((a, b) => (a.path + " " + a.rule < b.path + " " + b.rule ? -1 : 1));
const vs = (...pairs: [string, solution.Rule][]) => sorted(pairs.map(([path, rule]) => ({ path, rule })));

const e = (id: string, salary: number, reports: Employee[] = [], name = id.toUpperCase()): Employee => ({
  id,
  name,
  salary,
  reports,
});

const company = () =>
  e("ceo", 500, [
    e("cto", 300, [e("ann", 150), e("bob", 140, [e("cat", 90)])]),
    e("cfo", 280, [e("dan", 120)]),
  ]);

export function run(): [string, string, string][] {
  if (typeof solution.validateTree !== "function") throw new Error("__signature_mismatch__");
  const check = (root: Employee) => () => sorted(solution.validateTree(root));
  return [
    ["a valid tree has no violations", show([]), attempt(check(company()))],
    ["one employee, no reports", show([]), attempt(check(e("solo", 100)))],
    ["an empty name", show(vs(["ceo/cfo/dan", "missing name"])), attempt(check(
      e("ceo", 500, [e("cto", 300, [e("ann", 150), e("bob", 140, [e("cat", 90)])]), e("cfo", 280, [e("dan", 120, [], "  ")])]),
    ))],
    ["paid the same as the manager is a violation", show(vs(["ceo/cto", "not paid less than manager"])), attempt(check(
      e("ceo", 300, [e("cto", 300)]),
    ))],
    ["the salary rule compares with the direct manager only", show(vs(["ceo/a/b", "not paid less than manager"])), attempt(check(
      e("ceo", 500, [e("a", 100, [e("b", 200)])]),
    ))],
    ["more than three reports", show(vs(["ceo", "too many reports"])), attempt(check(
      e("ceo", 500, [e("a", 1), e("b", 1), e("c", 1), e("d", 1)]),
    ))],
    ["exactly three reports is fine", show([]), attempt(check(e("ceo", 500, [e("a", 1), e("b", 1), e("c", 1)])))],
    ["a duplicate id flags every copy, in different branches", show(vs(["ceo/a/x", "duplicate id"], ["ceo/b/x", "duplicate id"])), attempt(check(
      e("ceo", 500, [e("a", 100, [e("x", 50)]), e("b", 100, [e("x", 50)])]),
    ))],
    ["a deep path", show(vs(["l0/l1/l2/l3/l4/l5", "not paid less than manager"])), attempt(check(
      e("l0", 60, [e("l1", 50, [e("l2", 40, [e("l3", 30, [e("l4", 20, [e("l5", 25)])])])])]),
    ))],
    ["several rules broken by one employee", show(vs(["ceo/m", "missing name"], ["ceo/m", "not paid less than manager"], ["ceo/m", "too many reports"])), attempt(check(
      e("ceo", 100, [e("m", 100, [e("a", 1), e("b", 1), e("c", 1), e("d", 1)], "")]),
    ))],
  ];
}
