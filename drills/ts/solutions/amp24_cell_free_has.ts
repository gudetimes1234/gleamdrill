export function isFree(occupied, [x, y]) {
  return !occupied.has(`${x},${y}`);
}
