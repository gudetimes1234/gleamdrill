export function move(game) {
  if (game.status === "dead") return game;
  const { width, height, dir, food } = game;
  let [x, y] = game.snake[0];
  if (dir === "up") y--;
  else if (dir === "down") y++;
  else if (dir === "left") x--;
  else x++;
  if (x < 0 || x >= width || y < 0 || y >= height) return { ...game, status: "dead" };

  // Work on a copy, so the pushes and pops below cannot reach the caller.
  const snake = game.snake.slice();
  snake.unshift([x, y]);
  const [fx, fy] = food[0] ?? [];
  const eats = fx === x && fy === y;
  if (!eats) snake.pop();
  return { ...game, snake, food: eats ? food.slice(1) : food };
}
