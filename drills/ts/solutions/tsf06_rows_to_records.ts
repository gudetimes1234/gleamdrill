export type Player = { name: string; score: number; rank: number };

// filter first, so map's index counts only the rows that are kept.
export function toPlayers(rows: [string, number][]): Player[] {
  return rows
    .filter(([name]) => name !== "")
    .map(([name, score], i) => ({ name, score, rank: i + 1 }));
}
