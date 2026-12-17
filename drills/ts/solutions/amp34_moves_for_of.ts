const STEP = { U: [0, -1], D: [0, 1], L: [-1, 0], R: [1, 0] };

export function follow(start, moves) {
  let [x, y] = start;
  for (const move of moves) {
    const [dx, dy] = STEP[move];
    x += dx;
    y += dy;
  }
  return [x, y];
}
