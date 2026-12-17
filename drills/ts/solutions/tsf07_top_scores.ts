export type Player = { name: string; score: number };

// Negative when a should come first, positive when b should.
function byScoreThenName(a: Player, b: Player): number {
  if (a.score !== b.score) return b.score - a.score; // higher score first
  return a.name < b.name ? -1 : a.name > b.name ? 1 : 0;
}

export function top(players: Player[], n: number): Player[] {
  // sort changes the array it is called on, so sort a copy.
  return [...players].sort(byScoreThenName).slice(0, Math.max(0, n));
}
