// Fix. move(game) runs one tick of a snake game in game.dir and returns the
// new game. A game is { width, height, snake, dir, food, status }: snake is a
// list of [x, y] cells, head first, and row 0 is the top; food[0] is the food
// on the board. Every rule of the move is right, but the game you pass in is
// not the same afterwards, and move must never change it. Run it, read what
// fails, then fix it.
export function move(game) {
  if (game.status === "dead") return game;
  const { width, height, dir, food } = game;
  let [x, y] = game.snake[0];
  if (dir === "up") y--;
  else if (dir === "down") y++;
  else if (dir === "left") x--;
  else x++;
  if (x < 0 || x >= width || y < 0 || y >= height) return { ...game, status: "dead" };

  const snake = game.snake;
  snake.unshift([x, y]);
  const [fx, fy] = food[0] ?? [];
  const eats = fx === x && fy === y;
  if (!eats) snake.pop();
  return { ...game, snake, food: eats ? food.slice(1) : food };
}
