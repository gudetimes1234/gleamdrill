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

export function run(): [string, string, string][] {
  if (typeof solution.countLeaves !== "function") throw new Error("__signature_mismatch__");
  return [
    ["one number", show(1), attempt(() => solution.countLeaves(7))],
    ["null counts as a value", show(1), attempt(() => solution.countLeaves(null))],
    ["an object of plain values", show(3), attempt(() => solution.countLeaves({ a: 1, b: "x", c: true }))],
    ["an empty object", show(0), attempt(() => solution.countLeaves({}))],
    ["an empty array", show(0), attempt(() => solution.countLeaves([]))],
    ["an array of numbers", show(3), attempt(() => solution.countLeaves([1, 2, 3]))],
    ["objects inside an array", show(3), attempt(() => solution.countLeaves([{ a: 1 }, { b: 2, c: 3 }]))],
    ["an array inside an object", show(3), attempt(() => solution.countLeaves({ id: 1, tags: ["a", "b"] }))],
    ["deep nesting, with null and false", show(3), attempt(() => solution.countLeaves({ a: [{ b: [null, [false]] }], c: "end" }))],
  ];
}
