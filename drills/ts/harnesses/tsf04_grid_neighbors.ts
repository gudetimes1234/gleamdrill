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
  if (typeof solution.neighbors !== "function") throw new Error("__signature_mismatch__");
  const { neighbors } = solution;
  return [
    ["the middle of a 3x3 board has four", show([[1, 0], [1, 2], [0, 1], [2, 1]]), attempt(() => neighbors([1, 1], 3, 3))],
    ["the top-left corner has two", show([[0, 1], [1, 0]]), attempt(() => neighbors([0, 0], 3, 3))],
    ["the bottom-right corner has two", show([[2, 1], [1, 2]]), attempt(() => neighbors([2, 2], 3, 3))],
    ["the top edge has three", show([[1, 1], [0, 0], [2, 0]]), attempt(() => neighbors([1, 0], 3, 3))],
    ["a 1x1 board has none", show([]), attempt(() => neighbors([0, 0], 1, 1))],
    ["a board one row high", show([[1, 0], [3, 0]]), attempt(() => neighbors([2, 0], 5, 1))],
  ];
}
