export type Player = { name: string; score: number };

function beats(a: Player, b: Player): boolean {
  return a.score > b.score || (a.score === b.score && a.name < b.name);
}

// Brute force: find the best of what is left, n times.
export function top(players: Player[], n: number): Player[] {
  const left = [...players];
  const result: Player[] = [];
  while (result.length < n && left.length > 0) {
    let best = 0;
    for (let i = 1; i < left.length; i++) {
      if (beats(left[i], left[best])) best = i;
    }
    result.push(left[best]);
    left.splice(best, 1);
  }
  return result;
}
