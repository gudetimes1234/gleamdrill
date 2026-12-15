export type Point = [number, number];

// Every candidate spelled out, then one loop keeps the ones on the board.
export function neighbors(point: Point, width: number, height: number): Point[] {
  const x = point[0];
  const y = point[1];
  const candidates: Point[] = [
    [x, y - 1],
    [x, y + 1],
    [x - 1, y],
    [x + 1, y],
  ];
  const result: Point[] = [];
  for (const candidate of candidates) {
    const onBoard =
      candidate[0] >= 0 && candidate[0] < width && candidate[1] >= 0 && candidate[1] < height;
    if (onBoard) result.push(candidate);
  }
  return result;
}
