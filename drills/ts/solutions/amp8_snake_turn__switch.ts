function keyDir(key) {
  switch (key) {
    case "ArrowUp": case "w": case "W": return "up";
    case "ArrowDown": case "s": case "S": return "down";
    case "ArrowLeft": case "a": case "A": return "left";
    case "ArrowRight": case "d": case "D": return "right";
    default: return null;
  }
}

const vertical = (dir) => dir === "up" || dir === "down";

export function turn(game, key) {
  const dir = keyDir(key);
  if (game.status === "dead" || dir === null || dir === game.dir) return game;
  // Same axis but not the same direction can only mean straight back.
  const reverses = vertical(dir) === vertical(game.dir);
  if (reverses && game.snake.length > 1) return game;
  return { ...game, dir };
}
