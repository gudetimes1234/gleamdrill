const KEYS = new Map([
  ["ArrowUp", "up"], ["w", "up"], ["W", "up"],
  ["ArrowDown", "down"], ["s", "down"], ["S", "down"],
  ["ArrowLeft", "left"], ["a", "left"], ["A", "left"],
  ["ArrowRight", "right"], ["d", "right"], ["D", "right"],
]);

const OPPOSITE = { up: "down", down: "up", left: "right", right: "left" };

export function turn(game, key) {
  if (game.status === "dead") return game;
  const dir = KEYS.get(key);
  if (dir === undefined || dir === game.dir) return game;
  if (game.snake.length > 1 && dir === OPPOSITE[game.dir]) return game;
  return { ...game, dir };
}
