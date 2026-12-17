export type Row = { id: string; managerId: string | null };

export function findCycle(rows: Row[]): string[] | null {
  const manager = new Map(rows.map((r) => [r.id, r.managerId]));
  const up = (id: string | null): string | null =>
    id !== null && manager.has(id) ? manager.get(id)! : null;
  const cleared = new Set<string>();

  for (const { id: start } of rows) {
    if (cleared.has(start)) continue;
    // Floyd: the hare climbs two for the tortoise's one. If the chain reaches
    // the top they never meet; if it loops, the hare laps the tortoise.
    let slow: string | null = start;
    let fast: string | null = start;
    do {
      slow = up(slow);
      fast = up(up(fast));
    } while (fast !== null && slow !== fast);

    if (fast === null) {
      for (let id: string | null = start; id !== null && manager.has(id); id = up(id)) cleared.add(id);
      continue;
    }
    // Restart one pointer at the start: stepping both by one, they meet where
    // the loop begins. Then walk the loop once to list it.
    let entry: string = start;
    let meet: string = slow!;
    while (entry !== meet) {
      entry = up(entry)!;
      meet = up(meet)!;
    }
    const cycle = [entry];
    for (let id = up(entry)!; id !== entry; id = up(id)!) cycle.push(id);
    return [...cycle, entry];
  }
  return null;
}
