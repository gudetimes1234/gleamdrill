export type Point = [number, number]; // [x, y]; row 0 is the top

const DIRECTIONS: Point[] = [
  [0, -1], // up
  [0, 1], // down
  [-1, 0], // left
  [1, 0], // right
];

// Destructure in the parameter list; an arrow taking [dx, dy] needs ( ).
export function neighbors([x, y]: Point, width: number, height: number): Point[] {
  return DIRECTIONS.map(([dx, dy]): Point => [x + dx, y + dy]).filter(
    ([nx, ny]) => nx >= 0 && nx < width && ny >= 0 && ny < height,
  );
}
