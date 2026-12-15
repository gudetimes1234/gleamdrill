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
  if (typeof solution.runningTotals !== "function") throw new Error("__signature_mismatch__");
  const { runningTotals } = solution;
  return [
    ["an empty list", show([]), attempt(() => runningTotals([]))],
    ["one number", show([5]), attempt(() => runningTotals([5]))],
    ["1, 2, 3", show([1, 3, 6]), attempt(() => runningTotals([1, 2, 3]))],
    ["negatives", show([3, 2, 0]), attempt(() => runningTotals([3, -1, -2]))],
    ["zeros", show([0, 0]), attempt(() => runningTotals([0, 0]))],
    [
      "does not change its input",
      show([1, 2]),
      attempt(() => {
        const input = [1, 2];
        runningTotals(input);
        return input;
      }),
    ],
  ];
}
