export function headcount(root) {
  // Everyone, top first, so every report comes after their manager.
  const order = [root];
  for (let i = 0; i < order.length; i++) order.push(...order[i].reports);

  // Bottom first, every report's size is known before their manager's.
  const size = new Map();
  for (const employee of order.reverse()) {
    let total = 1;
    for (const report of employee.reports) total += size.get(report.id);
    size.set(employee.id, total);
  }
  return new Map([...size].map(([id, total]) => [id, total - 1]));
}
