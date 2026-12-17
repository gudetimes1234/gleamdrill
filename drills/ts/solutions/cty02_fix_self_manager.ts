export function hasCycle(rows) {
  const manager = new Map(rows.map((row) => [row.id, row.managerId]));
  for (const { id: start } of rows) {
    const seen = new Set();
    let id = start;
    while (manager.has(id)) {
      if (seen.has(id)) return true;
      seen.add(id);
      id = manager.get(id);
    }
  }
  return false;
}
