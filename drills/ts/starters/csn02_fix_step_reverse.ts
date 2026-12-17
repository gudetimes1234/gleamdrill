// Fix. A snake game: createGame(width, height, snake, food) starts one and
// step(game, dir) returns the next state without changing the game it was
// given. snake is a list of [x, y] cells, head first, and row 0 is the top.
// A turn straight back the way the snake is heading must be ignored: the
// snake keeps going. Walls and the snake's own body kill it, and food[0]
// grows it by one. One rule is wrong. Run it, read what fails, then fix it.
const DELTA = {
  up: [0, -1],
  down: [0, 1],
  left: [-1, 0],
  right: [1, 0],
};

const OPPOSITE = {
  up: "down",
  down: "up",
  left: "right",
  right: "left",
};

const same = (a, b) => a[0] === b[0] && a[1] === b[1];

function heading(snake) {
  if (snake.length < 2) return "right";
  const [[hx, hy], [nx, ny]] = snake;
  if (hx > nx) return "right";
  if (hx < nx) return "left";
  return hy > ny ? "down" : "up";
}

export function createGame(width, height, snake, food) {
  return {
    width,
    height,
    snake: snake.map(([x, y]) => [x, y]),
    dir: heading(snake),
    food: food.map(([x, y]) => [x, y]),
    status: "playing",
  };
}

export function step(game, dir) {
  if (game.status === "dead") return game;
  if (dir === OPPOSITE[game.dir]) return game;
  const [dx, dy] = DELTA[dir];
  const [hx, hy] = game.snake[0];
  const head = [hx + dx, hy + dy];

  const offBoard = head[0] < 0 || head[1] < 0 || head[0] >= game.width || head[1] >= game.height;
  if (offBoard) return { ...game, dir, status: "dead" };

  const eats = game.food.length > 0 && same(head, game.food[0]);
  // The tail moves out of the way this tick unless the snake is growing.
  const body = eats ? game.snake : game.snake.slice(0, -1);
  if (body.some((part) => same(part, head))) return { ...game, dir, status: "dead" };

  return {
    ...game,
    dir,
    snake: [head, ...body],
    food: eats ? game.food.slice(1) : game.food,
  };
}
