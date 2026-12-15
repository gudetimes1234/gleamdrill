export type Employee = {
  id: string;
  name: string;
  salary: number;
  reports: Employee[];
};

// The rules, checked on every employee in the tree:
//   "missing name"                the name is empty or only spaces
//   "not paid less than manager"  salary >= their direct manager's salary
//   "too many reports"            more than MAX_REPORTS direct reports
//   "duplicate id"                the id appears more than once anywhere (flag every copy)
export type Rule = "missing name" | "not paid less than manager" | "too many reports" | "duplicate id";
export type Violation = { path: string; rule: Rule }; // path: ids from the root, "ceo/cto/ann"

export const MAX_REPORTS = 3;

export function validateTree(root: Employee): Violation[] {
  // todo
  return [];
}
