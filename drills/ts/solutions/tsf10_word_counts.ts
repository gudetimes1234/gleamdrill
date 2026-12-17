// A Map: any string is a safe key, and it keeps insertion order.
export function wordCounts(text: string): [string, number][] {
  const counts = new Map<string, number>();
  for (const word of text.toLowerCase().match(/[a-z]+/g) ?? []) {
    counts.set(word, (counts.get(word) ?? 0) + 1);
  }
  // Most frequent first; equal counts in alphabetical order.
  return [...counts].sort(([a, x], [b, y]) => y - x || (a < b ? -1 : 1));
}
