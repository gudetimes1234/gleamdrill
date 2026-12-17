export function reportsByManager(rows) {
  const reports = new Map();
  for (const { id } of rows) reports.set(id, []);
  for (const { id, managerId } of rows) {
    const list = reports.get(managerId);
    if (list !== undefined) list.push(id);
  }
  return reports;
}
