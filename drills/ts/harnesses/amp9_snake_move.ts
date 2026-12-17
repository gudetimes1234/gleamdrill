import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run: in a fix-and-finish drill the crash is the clue.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

type Point = [number, number];
type Dir = "up" | "down" | "left" | "right";
type Game = {
  width: number;
  height: number;
  snake: Point[];
  dir: Dir;
  food: Point[];
  status: "playing" | "dead";
};

const game = (dir: Dir, snake: Point[], food: Point[] = [], status: Game["status"] = "playing"): Game => ({
  width: 5,
  height: 5,
  snake,
  dir,
  food,
  status,
});
const view = (g: Game) => ({ status: g.status, snake: g.snake, food: g.food });

export function run(): [string, string, string][] {
  if (typeof solution.move !== "function") throw new Error("__signature_mismatch__");
  const move = (g: Game): Game => solution.move(g);
  const across: Point[] = [[2, 2], [1, 2], [0, 2]];
  return [
    [
      "a plain move right: head forward, tail follows",
      show({ status: "playing", snake: [[3, 2], [2, 2], [1, 2]], food: [[4, 4]] }),
      attempt(() => view(move(game("right", across, [[4, 4]])))),
    ],
    [
      "up goes toward row 0, down away from it",
      show([[[2, 1], [2, 2]], [[2, 3], [2, 2]]]),
      attempt(() => [move(game("up", [[2, 2], [2, 3]], [[4, 4]])).snake, move(game("down", [[2, 2], [2, 1]], [[4, 4]])).snake]),
    ],
    [
      "a move left",
      show([[1, 2], [2, 2], [3, 2]]),
      attempt(() => move(game("left", [[2, 2], [3, 2], [4, 2]], [[4, 4]])).snake),
    ],
    [
      "eating grows the snake by exactly one and serves the next food",
      show({ status: "playing", snake: [[3, 2], [2, 2], [1, 2], [0, 2]], food: [[0, 0]] }),
      attempt(() => view(move(game("right", across, [[3, 2], [0, 0]])))),
    ],
    [
      "eating the last food leaves an empty queue",
      show({ status: "playing", snake: [[2, 1], [2, 2], [1, 2], [0, 2]], food: [] }),
      attempt(() => view(move(game("up", across, [[2, 1]])))),
    ],
    [
      "with no food at all the snake just moves",
      show({ status: "playing", snake: [[3, 2], [2, 2], [1, 2]], food: [] }),
      attempt(() => view(move(game("right", across, [])))),
    ],
    [
      "x equal to width is off the board: dead, the snake stays put",
      show({ status: "dead", snake: [[4, 2], [3, 2]], food: [[0, 0]] }),
      attempt(() => view(move(game("right", [[4, 2], [3, 2]], [[0, 0]])))),
    ],
    [
      "y equal to height is off the board",
      show({ status: "dead", snake: [[1, 4], [1, 3]], food: [[0, 0]] }),
      attempt(() => view(move(game("down", [[1, 4], [1, 3]], [[0, 0]])))),
    ],
    [
      "the left and top walls kill too",
      show(["dead", "dead"]),
      attempt(() => [move(game("left", [[0, 3], [1, 3]])).status, move(game("up", [[3, 0], [3, 1]])).status]),
    ],
    [
      "a one-cell snake moves into the corner and stays one cell",
      show({ status: "playing", snake: [[4, 4]], food: [[0, 0]] }),
      attempt(() => view(move(game("down", [[4, 3]], [[0, 0]])))),
    ],
    [
      "a dead game is returned unchanged",
      show({ status: "dead", snake: [[4, 2], [3, 2]], food: [[0, 0]] }),
      attempt(() => view(move(game("right", [[4, 2], [3, 2]], [[0, 0]], "dead")))),
    ],
    [
      "move does not change the game it was given",
      show(game("right", across, [[3, 2], [0, 0]])),
      attempt(() => {
        const given = game("right", across, [[3, 2], [0, 0]]);
        move(given);
        move({ ...given, dir: "down" });
        return given;
      }),
    ],
  ];
}
