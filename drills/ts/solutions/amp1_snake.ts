export type Point = [number, number];
export type Dir = "up" | "down" | "left" | "right";
export type Status = "playing" | "dead";
export type Game = {
  width: number;
  height: number;
  snake: Point[];
  dir: Dir;
  food: Point[];
  status: Status;
};

const DELTA: Record<Dir, Point> = {
  up: [0, -1],
  down: [0, 1],
  left: [-1, 0],
  right: [1, 0],
};

const OPPOSITE: Record<Dir, Dir> = {
  up: "down",
  down: "up",
  left: "right",
  right: "left",
};

const same = (a: Point, b: Point) => a[0] === b[0] && a[1] === b[1];

function heading(snake: Point[]): Dir {
  if (snake.length < 2) return "right";
  const [[hx, hy], [nx, ny]] = snake;
  if (hx > nx) return "right";
  if (hx < nx) return "left";
  return hy > ny ? "down" : "up";
}

export function createGame(width: number, height: number, snake: Point[], food: Point[]): Game {
  return {
    width,
    height,
    snake: snake.map(([x, y]) => [x, y]),
    dir: heading(snake),
    food: food.map(([x, y]) => [x, y]),
    status: "playing",
  };
}

export function step(game: Game, dir: Dir): Game {
  if (game.status === "dead") return game;
  const next = dir === OPPOSITE[game.dir] ? game.dir : dir;
  const [dx, dy] = DELTA[next];
  const [hx, hy] = game.snake[0];
  const head: Point = [hx + dx, hy + dy];

  const offBoard = head[0] < 0 || head[1] < 0 || head[0] >= game.width || head[1] >= game.height;
  if (offBoard) return { ...game, dir: next, status: "dead" };

  const eats = game.food.length > 0 && same(head, game.food[0]);
  // The tail moves out of the way this tick unless the snake is growing.
  const body = eats ? game.snake : game.snake.slice(0, -1);
  if (body.some((part) => same(part, head))) return { ...game, dir: next, status: "dead" };

  return {
    ...game,
    dir: next,
    snake: [head, ...body],
    food: eats ? game.food.slice(1) : game.food,
  };
}
