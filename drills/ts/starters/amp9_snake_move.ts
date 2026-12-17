// Fix and finish. move() is close, but it was written in a hurry and the
// harness says some of it is wrong. Run it first and read what fails before
// you change anything.
//
// A game is { width, height, snake, dir, food, status }: snake is a list of
// [x, y] cells, head first, and row 0 is the top; dir is "up", "down", "left"
// or "right"; food[0] is the food on the board and the rest come after it;
// status is "playing" or "dead".
//
// move(game) runs one tick in game.dir:
// - A head that leaves the board kills the snake: status "dead", the snake
//   stays where it was.
// - A head that lands on food[0] grows the snake by one (the tail stays) and
//   the food becomes food.slice(1).
// - Otherwise the head moves forward and the tail follows.
// - A dead game is returned unchanged, and the game you were given is never
//   changed.
// Running into your own body is not part of this drill: ignore it.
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

  if (head[0] < 0 || head[1] < 0 || head[0] > game.width || head[1] > game.height) {
    return { ...game, status: "dead" };
  }

  const eats = same(head, game.food[0]);
  const snake = [head, ...game.snake.slice(0, -1)];
  const food = eats ? game.food.slice(1) : game.food;
  return { ...game, snake, food };
}
