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

const game = (dir: Dir, snake: Point[] = [[2, 2], [1, 2], [0, 2]], status: Game["status"] = "playing"): Game => ({
  width: 5,
  height: 5,
  snake,
  dir,
  food: [[4, 4]],
  status,
});
const copy = (g: Game): Game => JSON.parse(JSON.stringify(g));

export function run(): [string, string, string][] {
  if (typeof solution.turn !== "function") throw new Error("__signature_mismatch__");
  const turn = (g: Game, key: string): Game => solution.turn(g, key);
  const dirsAfter = (start: () => Game, keys: string[]) => () => keys.map((key) => turn(start(), key).dir);
  const goingUp = () => game("up", [[2, 2], [2, 3], [2, 4]]);
  return [
    ["ArrowUp turns a snake heading right to up", show("up"), attempt(() => turn(game("right"), "ArrowUp").dir)],
    ["w and W also mean up", show(["up", "up"]), attempt(dirsAfter(() => game("right"), ["w", "W"]))],
    [
      "ArrowDown, s and S mean down",
      show(["down", "down", "down"]),
      attempt(dirsAfter(() => game("right"), ["ArrowDown", "s", "S"])),
    ],
    [
      "ArrowLeft, a and A mean left",
      show(["left", "left", "left"]),
      attempt(dirsAfter(goingUp, ["ArrowLeft", "a", "A"])),
    ],
    [
      "ArrowRight, d and D mean right",
      show(["right", "right", "right"]),
      attempt(dirsAfter(goingUp, ["ArrowRight", "d", "D"])),
    ],
    [
      "any other key changes nothing",
      show([game("right"), game("right"), game("right")]),
      attempt(() => ["x", "Enter", " "].map((key) => turn(game("right"), key))),
    ],
    [
      "turning back into the neck is ignored",
      show(["right", "right", "right"]),
      attempt(dirsAfter(() => game("right"), ["ArrowLeft", "a", "A"])),
    ],
    [
      "pressing the way you are already going keeps it",
      show("right"),
      attempt(() => turn(game("right"), "d").dir),
    ],
    [
      "a one-cell snake has no neck, so it can turn straight back",
      show("left"),
      attempt(() => turn(game("right", [[2, 2]]), "ArrowLeft").dir),
    ],
    [
      "a dead game is returned unchanged",
      show(game("right", [[4, 2], [3, 2]], "dead")),
      attempt(() => turn(game("right", [[4, 2], [3, 2]], "dead"), "ArrowUp")),
    ],
    [
      "turning keeps the rest of the game as it was",
      show({ ...game("right"), dir: "down" }),
      attempt(() => turn(game("right"), "ArrowDown")),
    ],
    [
      "turn does not change the game it was given",
      show(game("right")),
      attempt(() => {
        const given = game("right");
        const before = copy(given);
        turn(given, "ArrowUp");
        turn(given, "s");
        return JSON.stringify(given) === JSON.stringify(before) ? before : given;
      }),
    ],
  ];
}
