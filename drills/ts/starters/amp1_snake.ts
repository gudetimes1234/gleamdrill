// Fix and finish. This snake is close: it was written in a hurry and the
// harness says some of it is wrong. Run it first and read what fails before
// you change anything.
export type Point = [number, number]; // [x, y]; row 0 is the top
export type Dir = "up" | "down" | "left" | "right";
export type Status = "playing" | "dead";
export type Game = {
  width: number;
  height: number;
  snake: Point[]; // head first
  dir: Dir;
  food: Point[]; // food[0] is on the board, the rest come after it
  status: Status;
};

const DELTA: Record<Dir, Point> = {
  up: [0, -1],
  down: [0, 1],
  left: [-1, 0],
  right: [1, 0],
};

function heading(snake: Point[]): Dir {
  if (snake.length < 2) return "right";
  const [[hx, hy], [nx, ny]] = snake;
  if (hx > nx) return "right";
  if (hx < nx) return "left";
  return hy > ny ? "down" : "up";
}

export function createGame(width: number, height: number, snake: Point[], food: Point[]): Game {
  return { width, height, snake, dir: heading(snake), food, status: "playing" };
}

export function step(game: Game, dir: Dir): Game {
  if (game.status === "dead") return game;
  const [dx, dy] = DELTA[dir];
  const [hx, hy] = game.snake[0];
  const head: Point = [hx + dx, hy + dy];

  if (head[0] < 0 || head[1] < 0 || head[0] > game.width || head[1] > game.height) {
    return { ...game, dir, status: "dead" };
  }

  // TODO: running into your own body should kill the snake.

  const snake = [head, ...game.snake.slice(0, -1)];
  let food = game.food;
  if (food.length > 0 && head[0] === food[0][0] && head[1] === food[0][1]) {
    food = food.slice(1);
  }
  return { ...game, dir, snake, food };
}
