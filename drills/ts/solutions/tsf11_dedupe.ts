// A Set keeps insertion order and ignores repeats.
export function dedupe(ids: string[]): string[] {
  return [...new Set(ids)];
}

export function firstRepeat(ids: string[]): string | null {
  const seen = new Set<string>();
  for (const id of ids) {
    if (seen.has(id)) return id;
    seen.add(id);
  }
  return null;
}
