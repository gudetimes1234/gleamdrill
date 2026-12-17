const same = (a, b) => a[0] === b[0] && a[1] === b[1];

export function hitsBody(snake, head, eating) {
  // The body after the move: the tail stays only when the snake eats.
  const body = eating ? snake : snake.slice(0, -1);
  return body.some((cell) => same(cell, head));
}
