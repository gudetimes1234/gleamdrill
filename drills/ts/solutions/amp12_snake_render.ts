export function render(game) {
  const { width, height, snake, food, status } = game;
  const grid = Array.from({ length: height }, () => Array(width).fill("."));
  // Paint back to front: whatever is drawn last wins its cell.
  if (food.length > 0) {
    const [fx, fy] = food[0];
    grid[fy][fx] = "*";
  }
  for (const [x, y] of snake.slice(1)) grid[y][x] = "o";
  const [hx, hy] = snake[0];
  grid[hy][hx] = status === "dead" ? "X" : "H";
  return grid.map((row) => row.join(""));
}
