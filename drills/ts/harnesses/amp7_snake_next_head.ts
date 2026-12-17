import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

type Point = [number, number];
type Dir = "up" | "down" | "left" | "right";

export function run(): [string, string, string][] {
  if (typeof solution.nextHead !== "function" || typeof solution.inBounds !== "function") {
    throw new Error("__signature_mismatch__");
  }
  const next = (head: Point, dir: Dir) => () => solution.nextHead(head, dir);
  const onBoard = (point: Point, width: number, height: number) => () => solution.inBounds(point, width, height);
  return [
    ["up goes toward row 0", show([2, 1]), attempt(next([2, 2], "up"))],
    ["down goes away from row 0", show([2, 3]), attempt(next([2, 2], "down"))],
    ["left takes one off x", show([1, 2]), attempt(next([2, 2], "left"))],
    ["right adds one to x", show([3, 2]), attempt(next([2, 2], "right"))],
    ["up from the top row gives y = -1", show([3, -1]), attempt(next([3, 0], "up"))],
    [
      "nextHead leaves the head it was given alone",
      show({ moved: [1, 4], head: [1, 3] }),
      attempt(() => {
        const head: Point = [1, 3];
        const moved = solution.nextHead(head, "down");
        return { moved, head };
      }),
    ],
    [
      "both top corners and both bottom corners are on the board",
      show([true, true, true, true]),
      attempt(() => [
        solution.inBounds([0, 0], 5, 4),
        solution.inBounds([4, 0], 5, 4),
        solution.inBounds([0, 3], 5, 4),
        solution.inBounds([4, 3], 5, 4),
      ]),
    ],
    ["x equal to width is off the board", show(false), attempt(onBoard([5, 2], 5, 4))],
    ["y equal to height is off the board", show(false), attempt(onBoard([2, 4], 5, 4))],
    [
      "a negative x or y is off the board",
      show([false, false]),
      attempt(() => [solution.inBounds([-1, 2], 5, 4), solution.inBounds([2, -1], 5, 4)]),
    ],
    [
      "on a wide, short board, x and y have different limits",
      show([true, false]),
      attempt(() => [solution.inBounds([6, 2], 7, 3), solution.inBounds([2, 6], 7, 3)]),
    ],
    [
      "right from the right edge leaves the board",
      show(false),
      attempt(() => solution.inBounds(solution.nextHead([4, 0], "right"), 5, 5)),
    ],
  ];
}
