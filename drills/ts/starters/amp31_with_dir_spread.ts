// Rewrite it with object spread. It copies fields by name, so it drops any it
// does not know about.
export function withDir(game, dir) {
  return { width: game.width, height: game.height, snake: game.snake, dir: dir, food: game.food, status: game.status };
}
