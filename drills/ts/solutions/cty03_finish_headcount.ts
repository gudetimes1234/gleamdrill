export function headcount(root) {
  const below = new Map();
  const count = (employee) => {
    let size = 1;
    for (const report of employee.reports) {
      size += count(report);
    }
    below.set(employee.id, size - 1);
    return size;
  };
  count(root);
  return below;
}
