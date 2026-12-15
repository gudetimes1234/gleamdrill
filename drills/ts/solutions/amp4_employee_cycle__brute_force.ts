export type Row = { id: string; managerId: string | null };

export function findCycle(rows: Row[]): string[] | null {
  const manager = new Map(rows.map((r) => [r.id, r.managerId]));

  // From every employee, climb with a fresh memory of this climb only.
  for (const { id: start } of rows) {
    const path: string[] = [];
    const onPath = new Set<string>();
    let id: string | null = start;
    while (id !== null && manager.has(id)) {
      if (onPath.has(id)) return [...path.slice(path.indexOf(id)), id];
      onPath.add(id);
      path.push(id);
      id = manager.get(id)!;
    }
  }
  return null;
}
