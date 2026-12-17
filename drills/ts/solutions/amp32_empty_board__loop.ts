export function emptyBoard(width, height) {
  const grid = [];
  for (let y = 0; y < height; y++) {
    const row = [];
    for (let x = 0; x < width; x++) row.push(".");
    grid.push(row);
  }
  return grid;
}
