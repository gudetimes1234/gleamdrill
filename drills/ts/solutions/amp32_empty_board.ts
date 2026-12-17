export function emptyBoard(width, height) {
  return Array.from({ length: height }, () => Array(width).fill("."));
}
