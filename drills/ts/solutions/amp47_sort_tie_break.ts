export function rank(pairs) {
  return pairs.sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
}
