// managerId is null at the top, and a managerId that names no employee also
// counts as the top. Return the first cycle found when walking up from each
// employee in list order, closed: ["b", "c", "b"] means b -> c -> b.
export type Row = { id: string; managerId: string | null };

export function findCycle(rows: Row[]): string[] | null {
  // todo
  return null;
}
