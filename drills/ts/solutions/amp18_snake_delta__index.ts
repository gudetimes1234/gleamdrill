const DELTA = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] };

export function step(head, dir) {
  return [head[0] + DELTA[dir][0], head[1] + DELTA[dir][1]];
}
