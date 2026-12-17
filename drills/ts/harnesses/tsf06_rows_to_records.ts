import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

export function run(): [string, string, string][] {
  if (typeof solution.toPlayers !== "function") throw new Error("__signature_mismatch__");
  const { toPlayers } = solution;
  return [
    ["no rows", show([]), attempt(() => toPlayers([]))],
    [
      "ranks count from 1 in row order",
      show([{ name: "Ana", score: 5, rank: 1 }, { name: "Ben", score: 3, rank: 2 }]),
      attempt(() => toPlayers([["Ana", 5], ["Ben", 3]])),
    ],
    [
      "a blank first row takes no rank",
      show([{ name: "Ana", score: 5, rank: 1 }, { name: "Ben", score: 3, rank: 2 }]),
      attempt(() => toPlayers([["", 1], ["Ana", 5], ["Ben", 3]])),
    ],
    [
      "a blank row in the middle",
      show([{ name: "Ana", score: 5, rank: 1 }, { name: "Cat", score: 9, rank: 2 }]),
      attempt(() => toPlayers([["Ana", 5], ["", 7], ["Cat", 9]])),
    ],
    ["only blank rows", show([]), attempt(() => toPlayers([["", 1], ["", 2]]))],
  ];
}
