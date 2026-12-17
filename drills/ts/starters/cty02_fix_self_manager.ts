// Fix. hasCycle(rows) is true when some employee, walking up from manager to
// manager, comes back to someone already on the walk. rows are
// { id, managerId }; managerId is null at the top, and a managerId that names
// nobody also counts as the top. It finds most loops but misses some. Run
// it, read what fails, then fix it.
export function hasCycle(rows) {
  const manager = new Map(rows.map((row) => [row.id, row.managerId]));
  for (const { id: start } of rows) {
    const seen = new Set();
    let id = start;
    // Walk up until the top.
    while (manager.has(id) && manager.get(id) !== id) {
      if (seen.has(id)) return true;
      seen.add(id);
      id = manager.get(id);
    }
  }
  return false;
}
