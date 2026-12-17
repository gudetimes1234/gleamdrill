export function snakeScores(width, height, food, moves) {
  let snake = [[0, 0]]; // head first
  let eaten = 0;
  const scores = [];
  for (const move of moves) {
    if (scores.at(-1) === -1) {
      scores.push(-1);
      continue;
    }
    let [x, y] = snake[0];
    if (move === "U") y--;
    if (move === "D") y++;
    if (move === "L") x--;
    if (move === "R") x++;
    const next = food[eaten];
    const eats = next !== undefined && next[0] === x && next[1] === y;
    const body = eats ? snake : snake.slice(0, -1);
    const offBoard = x < 0 || y < 0 || x >= width || y >= height;
    if (offBoard || body.some(([bx, by]) => bx === x && by === y)) {
      scores.push(-1);
      continue;
    }
    if (eats) eaten++;
    snake = [[x, y], ...body];
    scores.push(eaten);
  }
  return scores;
}
