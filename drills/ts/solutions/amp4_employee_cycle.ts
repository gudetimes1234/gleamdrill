export type Row = { id: string; managerId: string | null };

const WHITE = 0; // not seen yet
const GREY = 1; // on the walk in progress
const BLACK = 2; // seen before, and known to reach the top

export function findCycle(rows: Row[]): string[] | null {
  const manager = new Map(rows.map((r) => [r.id, r.managerId]));
  const colour = new Map<string, number>();

  for (const { id: start } of rows) {
    if ((colour.get(start) ?? WHITE) !== WHITE) continue;
    const walk: string[] = [];
    let id: string | null = start;
    while (id !== null && manager.has(id) && (colour.get(id) ?? WHITE) === WHITE) {
      colour.set(id, GREY);
      walk.push(id);
      id = manager.get(id)!;
    }
    // Stopped on a grey id: this walk came back to itself.
    if (id !== null && colour.get(id) === GREY) {
      const cycle = walk.slice(walk.indexOf(id));
      return [...cycle, id];
    }
    for (const done of walk) colour.set(done, BLACK);
  }
  return null;
}
