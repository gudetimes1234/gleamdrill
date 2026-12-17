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

export function run(): [string, string, string][] {
  if (typeof solution.snakeScores !== "function") throw new Error("__signature_mismatch__");
  const play = (width: number, height: number, food: Point[], moves: string) => () =>
    solution.snakeScores(width, height, food, moves);
  return [
    // LeetCode's example, with its [row, col] food turned into [x, y].
    ["LeetCode's example", show([0, 0, 1, 1, 2, -1]), attempt(play(3, 2, [[2, 1], [1, 0]], "RDRULU"))],
    ["no moves, no scores", show([]), attempt(play(3, 3, [[1, 0]], ""))],
    ["no food: the score stays 0", show([0, 0, 0, 0]), attempt(play(3, 3, [], "RDLU"))],
    ["the top wall on the first move", show([-1]), attempt(play(3, 3, [], "U"))],
    ["the right wall ends it, and every move after is -1", show([0, -1, -1, -1]), attempt(play(2, 3, [], "RRDD"))],
    ["y equal to height is off the board", show([0, 0, -1]), attempt(play(3, 2, [], "RDD"))],
    [
      "food appears one at a time: the second is not there until the first is eaten",
      show([0, 0, 1, 1, 2]),
      attempt(play(3, 2, [[2, 1], [1, 0]], "RRDLU")),
    ],
    [
      "a snake that fills the board can chase its own tail",
      show([1, 2, 3, 3, 3, 3, 3, 3]),
      attempt(play(2, 2, [[1, 0], [1, 1], [0, 1]], "RDLURDLU")),
    ],
    [
      "biting the body ends it",
      show([1, 2, 3, 4, -1, -1]),
      attempt(play(3, 3, [[1, 0], [2, 0], [2, 1], [1, 1]], "RRDLUR")),
    ],
    [
      "a two-cell snake can turn straight back onto its tail",
      show([1, 1, 1]),
      attempt(play(3, 1, [[1, 0]], "RLR")),
    ],
    ["a one-cell snake can turn straight back", show([0, 0, 0]), attempt(play(3, 3, [], "RLR"))],
    [
      "eating every food, then playing on",
      show([1, 2, 2, 2]),
      attempt(play(4, 2, [[1, 0], [2, 0]], "RRRD")),
    ],
  ];
}
