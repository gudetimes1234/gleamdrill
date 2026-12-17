export function isFree(occupied, [x, y]) {
  return ![...occupied].includes(`${x},${y}`);
}
