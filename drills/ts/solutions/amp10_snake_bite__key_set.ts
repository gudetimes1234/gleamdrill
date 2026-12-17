// The comma matters: without it [1, 12] and [11, 2] would both be "112".
const key = ([x, y]) => `${x},${y}`;

export function hitsBody(snake, head, eating) {
  const occupied = new Set(snake.map(key));
  if (!eating) occupied.delete(key(snake[snake.length - 1]));
  return occupied.has(key(head));
}
