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
  if (typeof solution.typeOf !== "function") throw new Error("__signature_mismatch__");
  return [
    ["a string, a number and a boolean", show(["string", "number", "boolean"]), attempt(() => ["hi", 42, false].map((v) => solution.typeOf(v)))],
    ["null is not an object", show("null"), attempt(() => solution.typeOf(null))],
    ["an empty array", show("array"), attempt(() => solution.typeOf([]))],
    ["an array of objects is an array", show("array"), attempt(() => solution.typeOf([{ a: 1 }, { b: 2 }]))],
    ["an empty object", show("object"), attempt(() => solution.typeOf({}))],
    ["an object holding an array and a null is an object", show("object"), attempt(() => solution.typeOf({ list: [1], none: null }))],
    ["zero, the empty string and false are not null", show(["number", "string", "boolean"]), attempt(() => [0, "", false].map((v) => solution.typeOf(v)))],
    ["every kind in one array", show(["null", "array", "object", "string", "number", "boolean"]), attempt(() => [null, [1], { a: 1 }, "s", 1.5, true].map((v) => solution.typeOf(v)))],
  ];
}
