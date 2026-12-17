// <T> means "any item type"; keyOf is a function you are handed.
export function groupBy<T>(items: T[], keyOf: (item: T) => string): Record<string, T[]> {
  const groups: Record<string, T[]> = {};
  for (const item of items) {
    const key = keyOf(item);
    // hasOwn, not groups[key] === undefined: {} already has a "constructor".
    if (!Object.hasOwn(groups, key)) groups[key] = [];
    groups[key].push(item);
  }
  return groups;
}
