const DELTA = {
  up: [0, -1],
  down: [0, 1],
  left: [-1, 0],
  right: [1, 0],
};

const same = (a, b) => a[0] === b[0] && a[1] === b[1];

export function move(game) {
  if (game.status === "dead") return game;
  const [dx, dy] = DELTA[game.dir];
  const [hx, hy] = game.snake[0];
  const head = [hx + dx, hy + dy];

  const offBoard = head[0] < 0 || head[1] < 0 || head[0] >= game.width || head[1] >= game.height;
  if (offBoard) return { ...game, status: "dead" };

  const eats = game.food.length > 0 && same(head, game.food[0]);
  // The tail stays on a tick that eats; that is what growing by one means.
  const body = eats ? game.snake : game.snake.slice(0, -1);
  return {
    ...game,
    snake: [head, ...body],
    food: eats ? game.food.slice(1) : game.food,
  };
}
