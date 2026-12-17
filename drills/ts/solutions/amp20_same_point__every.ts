export function samePoint(a, b) {
  return a.every((value, i) => value === b[i]);
}
