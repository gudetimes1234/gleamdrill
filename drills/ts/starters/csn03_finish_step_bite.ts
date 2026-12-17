// Finish. A snake game: createGame(width, height, snake, food) starts one and
// step(game, dir) returns the next state without changing the game it was
// given. snake is a list of [x, y] cells, head first, and row 0 is the top.
// Everything works except running into your own body, which must set status
// to "dead" and leave the snake where it was. Chasing your own tail is legal
// when the snake is not eating, because the tail moves away on the same tick.
// Fill in the TODO.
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
  const next = dir === OPPOSITE[game.dir] ? game.dir : dir;
  const [dx, dy] = DELTA[next];
  const [hx, hy] = game.snake[0];
  const head = [hx + dx, hy + dy];

  const offBoard = head[0] < 0 || head[1] < 0 || head[0] >= game.width || head[1] >= game.height;
  if (offBoard) return { ...game, dir: next, status: "dead" };

  const eats = game.food.length > 0 && same(head, game.food[0]);
  // The tail moves out of the way this tick unless the snake is growing.
  const body = eats ? game.snake : game.snake.slice(0, -1);
  // TODO: if the head lands on a cell of the body, the snake dies here.

  return {
    ...game,
    dir: next,
    snake: [head, ...body],
    food: eats ? game.food.slice(1) : game.food,
  };
}
