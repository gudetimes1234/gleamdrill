// Works. Rewrite it with slice.
export function dropTail(snake) {
  const body = [];
  for (let i = 0; i < snake.length - 1; i++) body.push(snake[i]);
  return body;
}
