const DELTA = {
  up: [0, -1],
  down: [0, 1],
  left: [-1, 0],
  right: [1, 0],
};

export function nextHead(head, dir) {
  const [dx, dy] = DELTA[dir];
  return [head[0] + dx, head[1] + dy];
}

export function inBounds(point, width, height) {
  const [x, y] = point;
  return x >= 0 && y >= 0 && x < width && y < height;
}
