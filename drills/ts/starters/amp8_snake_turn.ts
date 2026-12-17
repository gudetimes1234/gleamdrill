// Fix and finish. turn() was written in a hurry and the harness says some of
// it is wrong. Run it first and read what fails before you change anything.
//
// A game is { width, height, snake, dir, food, status }: snake is a list of
// [x, y] cells, head first; dir is "up", "down", "left" or "right"; status is
// "playing" or "dead".
//
// turn(game, key) handles one key press:
// - "ArrowUp", "w" or "W" means up; "ArrowDown", "s" or "S" down;
//   "ArrowLeft", "a" or "A" left; "ArrowRight", "d" or "D" right.
// - Any other key returns the game unchanged.
// - A turn straight back into the snake's neck (the opposite of game.dir,
//   when the snake is longer than one cell) is ignored.
// - A dead game is returned unchanged.
// - Never change the game you were given: return a new one when dir changes.
const KEYS = {
  ArrowUp: "up",
  w: "up",
  ArrowDown: "down",
  s: "down",
  ArrowLeft: "left",
  a: "left",
  ArrowRight: "right",
  d: "right",
};

const OPPOSITE = { up: "down", down: "up", left: "right", right: "left" };

export function turn(game, key) {
  if (game.status === "dead") return game;
  const dir = KEYS[key];
  if (!dir) return game;
  if (dir === OPPOSITE[game.dir]) return game;
  game.dir = dir;
  return game;
}
