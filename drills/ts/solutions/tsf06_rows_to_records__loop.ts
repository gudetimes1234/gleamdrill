export type Player = { name: string; score: number; rank: number };

// The rank is how many players are already in the list, plus one.
export function toPlayers(rows: [string, number][]): Player[] {
  const players: Player[] = [];
  for (const [name, score] of rows) {
    if (name === "") continue;
    players.push({ name, score, rank: players.length + 1 });
  }
  return players;
}
