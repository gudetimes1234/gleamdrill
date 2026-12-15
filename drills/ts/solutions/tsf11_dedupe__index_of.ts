// Brute force: indexOf finds the first copy, so a later copy is a repeat.
export function dedupe(ids: string[]): string[] {
  return ids.filter((id, i) => ids.indexOf(id) === i);
}

export function firstRepeat(ids: string[]): string | null {
  for (let i = 0; i < ids.length; i++) {
    if (ids.indexOf(ids[i]) < i) return ids[i];
  }
  return null;
}
