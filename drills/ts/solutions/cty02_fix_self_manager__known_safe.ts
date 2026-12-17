export function hasCycle(rows) {
  const manager = new Map(rows.map((row) => [row.id, row.managerId]));
  // Everyone on a finished walk is known to reach the top.
  const safe = new Set();
  for (const { id: start } of rows) {
    const walk = new Set();
    let id = start;
    while (manager.has(id) && !safe.has(id)) {
      if (walk.has(id)) return true;
      walk.add(id);
      id = manager.get(id);
    }
    for (const done of walk) safe.add(done);
  }
  return false;
}
