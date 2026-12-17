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

const key = ([x, y]: Point) => `${x},${y}`;

function heading(snake: Point[]): Dir {
  if (snake.length < 2) return "right";
  const [[hx, hy], [nx, ny]] = snake;
  if (hx !== nx) return hx > nx ? "right" : "left";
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
  const dead = (d: Dir): Game => ({ ...game, dir: d, status: "dead" });

  const vertical = (d: Dir) => d === "up" || d === "down";
  // A turn on the same axis is either straight on or straight back; only a
  // change of axis is a real turn.
  const next = vertical(dir) === vertical(game.dir) ? game.dir : dir;

  let [x, y] = game.snake[0];
  switch (next) {
    case "up": y -= 1; break;
    case "down": y += 1; break;
    case "left": x -= 1; break;
    case "right": x += 1; break;
  }
  if (x < 0 || y < 0 || x >= game.width || y >= game.height) return dead(next);
  const head: Point = [x, y];

  const eats = game.food.length > 0 && key(game.food[0]) === key(head);
  const occupied = new Set(game.snake.map(key));
  if (!eats) occupied.delete(key(game.snake[game.snake.length - 1]));
  if (occupied.has(key(head))) return dead(next);

  const snake = [head, ...game.snake];
  if (!eats) snake.pop();
  return { ...game, dir: next, snake, food: eats ? game.food.slice(1) : game.food };
}
