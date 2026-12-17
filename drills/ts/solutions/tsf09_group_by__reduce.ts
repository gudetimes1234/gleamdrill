// The same bucket-filling, threaded through reduce instead of a loop.
export function groupBy<T>(items: T[], keyOf: (item: T) => string): Record<string, T[]> {
  return items.reduce(
    (groups, item) => {
      const key = keyOf(item);
      if (!Object.hasOwn(groups, key)) groups[key] = [];
      groups[key].push(item);
      return groups;
    },
    {} as Record<string, T[]>,
  );
}
