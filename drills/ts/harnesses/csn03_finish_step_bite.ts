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

type Game = any;
const view = (g: Game) => ({ status: g.status, dir: g.dir, snake: g.snake, food: g.food });

function play(game: Game, moves: string): Game {
  const dirs: Record<string, string> = { U: "up", D: "down", L: "left", R: "right" };
  for (const m of moves) game = solution.step(game, dirs[m]);
  return game;
}

export function run(): [string, string, string][] {
  if (typeof solution.createGame !== "function" || typeof solution.step !== "function") {
    throw new Error("__signature_mismatch__");
  }
  const { createGame, step } = solution;
  const fresh = () => createGame(5, 5, [[2, 2], [1, 2], [0, 2]], [[4, 4]]);
  return [
    [
      "createGame reads the heading from head and neck",
      show({ status: "playing", dir: "right", snake: [[2, 2], [1, 2], [0, 2]], food: [[4, 4]] }),
      attempt(() => view(fresh())),
    ],
    [
      "a one-cell snake starts heading right",
      show("right"),
      attempt(() => createGame(3, 3, [[1, 1]], []).dir),
    ],
    [
      "plain move: head forward, tail follows",
      show({ status: "playing", dir: "right", snake: [[3, 2], [2, 2], [1, 2]], food: [[4, 4]] }),
      attempt(() => view(step(fresh(), "right"))),
    ],
    [
      "turning up moves toward row 0",
      show([[2, 1], [2, 2], [1, 2]]),
      attempt(() => step(fresh(), "up").snake),
    ],
    [
      "eating grows by exactly one and serves the next food",
      show({ status: "playing", dir: "right", snake: [[3, 2], [2, 2], [1, 2], [0, 2]], food: [[0, 0]] }),
      attempt(() => view(step(createGame(5, 5, [[2, 2], [1, 2], [0, 2]], [[3, 2], [0, 0]]), "right"))),
    ],
    [
      "after the last food the queue is empty and the game goes on",
      show({ status: "playing", dir: "right", snake: [[4, 2], [3, 2], [2, 2], [1, 2]], food: [] }),
      attempt(() => view(play(createGame(5, 5, [[2, 2], [1, 2], [0, 2]], [[3, 2]]), "RR"))),
    ],
    [
      "hitting the right wall kills, the snake stays put",
      show({ status: "dead", dir: "right", snake: [[4, 2], [3, 2]], food: [] }),
      attempt(() => view(step(createGame(5, 5, [[4, 2], [3, 2]], []), "right"))),
    ],
    [
      "hitting the top wall kills",
      show("dead"),
      attempt(() => step(createGame(5, 5, [[2, 0], [2, 1]], []), "up").status),
    ],
    [
      "hitting your own body kills",
      show("dead"),
      attempt(
        () => play(createGame(6, 6, [[2, 2], [1, 2], [0, 2], [0, 3], [1, 3], [2, 3], [3, 3]], []), "D").status,
      ),
    ],
    [
      "chasing your own tail is legal: it moves away this tick",
      show({ status: "playing", dir: "down", snake: [[1, 2], [1, 1], [2, 1], [2, 2]], food: [] }),
      attempt(() => view(step(createGame(4, 4, [[1, 1], [2, 1], [2, 2], [1, 2]], []), "down"))),
    ],
    [
      "eating keeps the tail where it is, so moving into it is a bite",
      show("dead"),
      attempt(() => step(createGame(4, 4, [[1, 1], [2, 1], [2, 2], [1, 2]], [[1, 2]]), "down").status),
    ],
    [
      "reversing is ignored: it keeps going the way it was",
      show([[3, 2], [2, 2], [1, 2]]),
      attempt(() => step(fresh(), "left").snake),
    ],
    [
      "a dead game stays dead",
      show({ status: "dead", dir: "right", snake: [[4, 2], [3, 2]], food: [] }),
      attempt(() => view(play(createGame(5, 5, [[4, 2], [3, 2]], []), "RUU"))),
    ],
    [
      "step does not change the game it was given",
      show({ status: "playing", dir: "right", snake: [[2, 2], [1, 2], [0, 2]], food: [[3, 2]] }),
      attempt(() => {
        const game = createGame(5, 5, [[2, 2], [1, 2], [0, 2]], [[3, 2]]);
        step(game, "right");
        step(game, "up");
        return view(game);
      }),
    ],
  ];
}
