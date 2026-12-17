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

// Every expected value is what the real JSON.stringify returns for the case.
export function run(): [string, string, string][] {
  if (typeof solution.stringify !== "function") throw new Error("__signature_mismatch__");
  return [
    ["a number, a boolean, null and a string", show(["42", "true", "null", '"hi"']), attempt(() => [42, true, null, "hi"].map((v) => solution.stringify(v)))],
    ["undefined at the top gives undefined", show(undefined), attempt(() => solution.stringify(undefined))],
    ["an empty array", show("[]"), attempt(() => solution.stringify([]))],
    ["an array of numbers", show("[1,2,3]"), attempt(() => solution.stringify([1, 2, 3]))],
    ["mixed values", show('[1,"a",true,null]'), attempt(() => solution.stringify([1, "a", true, null]))],
    ["NaN in an array is null", show("[null,0]"), attempt(() => solution.stringify([NaN, 0]))],
    ["nested arrays", show("[[1,[2]],[]]"), attempt(() => solution.stringify([[1, [2]], []]))],
    ["undefined and functions are null inside an array", show("[null,null,2]"), attempt(() => solution.stringify([undefined, () => 1, 2]))],
    ["deep nesting", show('[[[["deep"]]],"top"]'), attempt(() => solution.stringify([[[["deep"]]], "top"]))],
  ];
}
