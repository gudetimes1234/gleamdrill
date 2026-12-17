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
  const { next, canGo, after } = solution;
  if (typeof next !== "function" || typeof canGo !== "function" || typeof after !== "function") {
    throw new Error("__signature_mismatch__");
  }
  return [
    ["green, then yellow, then red, then green", show(["yellow", "red", "green"]), attempt(() => [next("green"), next("yellow"), next("red")])],
    ["only green means go", show([true, false, false]), attempt(() => [canGo("green"), canGo("yellow"), canGo("red")])],
    ["after 0 steps nothing changes", show("green"), attempt(() => after("green", 0))],
    ["after 2 steps", show("green"), attempt(() => after("yellow", 2))],
    ["after 4 steps goes round once and one more", show("yellow"), attempt(() => after("green", 4))],
    ["after a billion steps, instantly", show("green"), attempt(() => after("red", 1_000_000_000))],
  ];
}
