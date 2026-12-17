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
type Game = {
  width: number;
  height: number;
  snake: Point[];
  dir: "up" | "down" | "left" | "right";
  food: Point[];
  status: "playing" | "dead";
};

const game = (width: number, height: number, snake: Point[], food: Point[] = [], status: Game["status"] = "playing"): Game => ({
  width,
  height,
  snake,
  dir: "right",
  food,
  status,
});

export function run(): [string, string, string][] {
  if (typeof solution.render !== "function") throw new Error("__signature_mismatch__");
  const draw = (g: Game) => () => solution.render(g);
  return [
    ["a one-cell snake in the top-left corner", show(["H..", "..."]), attempt(draw(game(3, 2, [[0, 0]])))],
    ["rows are y and columns are x", show(["....", "...H"]), attempt(draw(game(4, 2, [[3, 1]])))],
    ["the body is drawn as o", show(["....", "ooH.", "...."]), attempt(draw(game(4, 3, [[2, 1], [1, 1], [0, 1]])))],
    [
      "a bent snake",
      show([".H.", ".oo", "..o"]),
      attempt(draw(game(3, 3, [[1, 0], [1, 1], [2, 1], [2, 2]]))),
    ],
    [
      "only food[0] is on the board",
      show(["*..", ".H.", "..."]),
      attempt(draw(game(3, 3, [[1, 1]], [[0, 0], [2, 2]]))),
    ],
    ["no food, no star", show(["...", "oH.", "..."]), attempt(draw(game(3, 3, [[1, 1], [0, 1]], [])))],
    [
      "a dead snake shows X for its head",
      show(["*..", ".oX"]),
      attempt(draw(game(3, 2, [[2, 1], [1, 1]], [[0, 0]], "dead"))),
    ],
    [
      "the head is drawn over the food",
      show(["oH.", "..."]),
      attempt(draw(game(3, 2, [[1, 0], [0, 0]], [[1, 0], [2, 1]]))),
    ],
    ["a 1 by 1 board", show(["H"]), attempt(draw(game(1, 1, [[0, 0]])))],
    ["one long row", show(["*...oH"]), attempt(draw(game(6, 1, [[5, 0], [4, 0]], [[0, 0]])))],
    [
      "the bottom-right corner",
      show([".....", ".....", "....o", "*...H"]),
      attempt(draw(game(5, 4, [[4, 3], [4, 2]], [[0, 3]]))),
    ],
    [
      "render does not change the game it was given",
      show(game(3, 2, [[1, 0], [0, 0]], [[2, 1], [0, 1]])),
      attempt(() => {
        const given = game(3, 2, [[1, 0], [0, 0]], [[2, 1], [0, 1]]);
        solution.render(given);
        return given;
      }),
    ],
  ];
}
