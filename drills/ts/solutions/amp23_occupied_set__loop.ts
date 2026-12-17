export function occupied(snake) {
  const keys = new Set();
  for (const [x, y] of snake) keys.add(`${x},${y}`);
  return keys;
}
