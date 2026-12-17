// Finish. An org chart is a tree of { id, reports } nodes, where reports are
// the direct reports. headcount(root) returns a Map from every id to the
// number of people below them: their reports, their reports' reports, and so
// on down. Someone with no reports has 0. count(employee) returns the size
// of the employee's whole subtree, themselves included. Fill in the TODOs.
export function headcount(root) {
  const below = new Map();
  const count = (employee) => {
    let size = 1;
    for (const report of employee.reports) {
      // TODO: add the size of this report's subtree.
    }
    // TODO: record how many people are below this employee.
    return size;
  };
  count(root);
  return below;
}
