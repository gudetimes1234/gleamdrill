export function nextHead(head, dir) {
  let [x, y] = head;
  switch (dir) {
    case "up": y -= 1; break;
    case "down": y += 1; break;
    case "left": x -= 1; break;
    case "right": x += 1; break;
  }
  return [x, y];
}

export function inBounds(point, width, height) {
  const [x, y] = point;
  return 0 <= x && x < width && 0 <= y && y < height;
}
