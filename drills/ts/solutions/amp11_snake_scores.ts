const STEP = { U: [0, -1], D: [0, 1], L: [-1, 0], R: [1, 0] };
const key = (x, y) => `${x},${y}`;

export function snakeScores(width, height, food, moves) {
  // body runs tail to head; cells before `tail` have already left the board.
  const body = [[0, 0]];
  let tail = 0;
  const occupied = new Set([key(0, 0)]);
  let eaten = 0;
  let over = false;
  const scores = [];

  for (const move of moves) {
    if (over) {
      scores.push(-1);
      continue;
    }
    const [hx, hy] = body[body.length - 1];
    const [dx, dy] = STEP[move];
    const x = hx + dx;
    const y = hy + dy;
    if (x < 0 || y < 0 || x >= width || y >= height) {
      over = true;
      scores.push(-1);
      continue;
    }
    const eats = eaten < food.length && food[eaten][0] === x && food[eaten][1] === y;
    if (eats) {
      eaten++;
    } else {
      const [tx, ty] = body[tail++];
      occupied.delete(key(tx, ty));
    }
    if (occupied.has(key(x, y))) {
      over = true;
      scores.push(-1);
      continue;
    }
    body.push([x, y]);
    occupied.add(key(x, y));
    scores.push(eaten);
  }
  return scores;
}
