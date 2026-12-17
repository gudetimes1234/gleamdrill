const key = (x, y) => `${x},${y}`;

export function render(game) {
  const { width, height, snake, food, status } = game;
  const head = key(...snake[0]);
  const body = new Set(snake.slice(1).map(([x, y]) => key(x, y)));
  const meal = food.length > 0 ? key(...food[0]) : null;

  // Ask each cell what is on it, in order of who wins.
  const cell = (x, y) => {
    const k = key(x, y);
    if (k === head) return status === "dead" ? "X" : "H";
    if (body.has(k)) return "o";
    if (k === meal) return "*";
    return ".";
  };

  const rows = [];
  for (let y = 0; y < height; y++) {
    let row = "";
    for (let x = 0; x < width; x++) row += cell(x, y);
    rows.push(row);
  }
  return rows;
}
