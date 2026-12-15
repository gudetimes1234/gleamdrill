// A plain object works too, if it has no prototype: Object.create(null).
export function wordCounts(text: string): [string, number][] {
  const counts: Record<string, number> = Object.create(null);
  const words = text.toLowerCase().match(/[a-z]+/g) ?? [];
  for (const word of words) {
    counts[word] = (counts[word] ?? 0) + 1;
  }
  return Object.entries(counts).sort((p, q) => q[1] - p[1] || p[0].localeCompare(q[0]));
}
