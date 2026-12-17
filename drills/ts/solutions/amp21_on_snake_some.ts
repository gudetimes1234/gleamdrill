export function onSnake(snake, point) {
  return snake.some(([x, y]) => x === point[0] && y === point[1]);
}
