export function drawRows(grid) {
  const lines = [];
  for (const row of grid) {
    let line = "";
    for (const cell of row) line += cell;
    lines.push(line);
  }
  return lines;
}
