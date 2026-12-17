export function occupied(snake) {
  return new Set(snake.map(([x, y]) => `${x},${y}`));
}
