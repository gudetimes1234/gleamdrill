// Works. Rewrite it with some.
export function onSnake(snake, point) {
  for (const [x, y] of snake) {
    if (x === point[0] && y === point[1]) return true;
  }
  return false;
}
