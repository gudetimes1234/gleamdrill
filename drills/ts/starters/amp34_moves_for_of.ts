const STEP = { U: [0, -1], D: [0, 1], L: [-1, 0], R: [1, 0] };

// Works. Rewrite the loop as for...of over the string.
export function follow(start, moves) {
  let [x, y] = start;
  for (let i = 0; i < moves.length; i++) {
    const [dx, dy] = STEP[moves[i]];
    x += dx;
    y += dy;
  }
  return [x, y];
}
