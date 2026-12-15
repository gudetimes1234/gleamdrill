export type Employee = {
  id: string;
  name: string;
  salary: number;
  reports: Employee[];
};

export type Rule = "missing name" | "not paid less than manager" | "too many reports" | "duplicate id";
export type Violation = { path: string; rule: Rule };

export const MAX_REPORTS = 3;

type Visit = { employee: Employee; path: string; manager: Employee | null };

export function validateTree(root: Employee): Violation[] {
  // One breadth-first walk lists every node with its path and manager; the
  // rules then run over a flat list, which is easier to read and to extend.
  const visits: Visit[] = [{ employee: root, path: root.id, manager: null }];
  for (let i = 0; i < visits.length; i++) {
    const { employee, path } = visits[i];
    for (const report of employee.reports) {
      visits.push({ employee: report, path: `${path}/${report.id}`, manager: employee });
    }
  }

  const ids = new Map<string, number>();
  for (const { employee } of visits) ids.set(employee.id, (ids.get(employee.id) ?? 0) + 1);

  const rules: [Rule, (v: Visit) => boolean][] = [
    ["missing name", (v) => v.employee.name.trim() === ""],
    ["not paid less than manager", (v) => v.manager !== null && v.employee.salary >= v.manager.salary],
    ["too many reports", (v) => v.employee.reports.length > MAX_REPORTS],
    ["duplicate id", (v) => ids.get(v.employee.id)! > 1],
  ];
  return visits.flatMap((v) => rules.filter(([, broken]) => broken(v)).map(([rule]) => ({ path: v.path, rule })));
}
