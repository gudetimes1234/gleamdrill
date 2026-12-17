export function inBounds([x, y], width, height) {
  const offBoard = x < 0 || y < 0 || x >= width || y >= height;
  return !offBoard;
}
