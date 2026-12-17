export type Employee = {
  id: string;
  name: string;
  salary: number;
  reports: Employee[];
};

export type Rule = "missing name" | "not paid less than manager" | "too many reports" | "duplicate id";
export type Violation = { path: string; rule: Rule };

export const MAX_REPORTS = 3;

export function validateTree(root: Employee): Violation[] {
  const seen = new Map<string, number>();
  const count = (e: Employee): void => {
    seen.set(e.id, (seen.get(e.id) ?? 0) + 1);
    e.reports.forEach(count);
  };
  count(root);

  const violations: Violation[] = [];
  const visit = (e: Employee, path: string, managerSalary: number | null): void => {
    const flag = (rule: Rule) => violations.push({ path, rule });
    if (e.name.trim() === "") flag("missing name");
    if (managerSalary !== null && e.salary >= managerSalary) flag("not paid less than manager");
    if (e.reports.length > MAX_REPORTS) flag("too many reports");
    if (seen.get(e.id)! > 1) flag("duplicate id");
    for (const report of e.reports) visit(report, `${path}/${report.id}`, e.salary);
  };
  visit(root, root.id, null);
  return violations;
}
