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
  if (typeof solution.dedupe !== "function" || typeof solution.firstRepeat !== "function") {
    throw new Error("__signature_mismatch__");
  }
  const { dedupe, firstRepeat } = solution;
  return [
    ["dedupe: empty", show([]), attempt(() => dedupe([]))],
    ["dedupe keeps the first copy, in order", show(["a", "b", "c"]), attempt(() => dedupe(["a", "b", "a", "c", "b"]))],
    ["dedupe: case matters", show(["A", "a"]), attempt(() => dedupe(["A", "a"]))],
    [
      "dedupe does not change its input",
      show(["x", "x"]),
      attempt(() => {
        const ids = ["x", "x"];
        dedupe(ids);
        return ids;
      }),
    ],
    ["firstRepeat: empty", show(null), attempt(() => firstRepeat([]))],
    ["firstRepeat: no repeats", show(null), attempt(() => firstRepeat(["x", "y"]))],
    ["firstRepeat: the first id seen twice", show("b"), attempt(() => firstRepeat(["a", "b", "b", "a"]))],
    ["firstRepeat: a, b, a, b", show("a"), attempt(() => firstRepeat(["a", "b", "a", "b"]))],
  ];
}
