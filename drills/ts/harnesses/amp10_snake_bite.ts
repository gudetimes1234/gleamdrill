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

// A snake heading left that has curled round on itself:
//   . . . .
//   . H o .
//   . t o .      H head at [1, 1], t tail at [1, 2]
//   . . . .
const curl: Point[] = [[1, 1], [2, 1], [2, 2], [1, 2]];

export function run(): [string, string, string][] {
  if (typeof solution.hitsBody !== "function") throw new Error("__signature_mismatch__");
  const hits = (snake: Point[], head: Point, eating: boolean) => () => solution.hitsBody(snake, head, eating);
  const long: Point[] = [[2, 2], [1, 2], [0, 2], [0, 3], [1, 3], [2, 3], [3, 3]];
  return [
    ["an empty cell is no hit", show(false), attempt(hits(curl, [1, 0], false))],
    ["landing on the neck is a hit", show(true), attempt(hits(curl, [2, 1], false))],
    ["landing in the middle of the body is a hit", show(true), attempt(hits(long, [1, 3], false))],
    ["moving into the tail cell is fine when not eating", show(false), attempt(hits(curl, [1, 2], false))],
    ["moving into the tail cell is a bite when eating", show(true), attempt(hits(curl, [1, 2], true))],
    ["a two-cell snake turning back onto its tail is safe", show(false), attempt(hits([[1, 0], [0, 0]], [0, 0], false))],
    ["the same turn while eating is a bite", show(true), attempt(hits([[1, 0], [0, 0]], [0, 0], true))],
    [
      "eating on an empty cell is no hit",
      show(false),
      attempt(hits(curl, [0, 1], true)),
    ],
    [
      "a one-cell snake never bites itself without eating",
      show(false),
      attempt(hits([[3, 3]], [3, 3], false)),
    ],
    [
      "x and y are not interchangeable: [2, 0] is not [0, 2]",
      show(false),
      attempt(hits([[1, 2], [0, 2], [0, 3]], [2, 0], false)),
    ],
    [
      "[1, 12] and [11, 2] are different cells",
      show(false),
      attempt(hits([[11, 3], [11, 2], [10, 2]], [1, 12], false)),
    ],
    [
      "hitsBody does not change the snake it was given",
      show(curl),
      attempt(() => {
        const given: Point[] = JSON.parse(JSON.stringify(curl));
        solution.hitsBody(given, [1, 2], false);
        solution.hitsBody(given, [1, 2], true);
        return given;
      }),
    ],
  ];
}
