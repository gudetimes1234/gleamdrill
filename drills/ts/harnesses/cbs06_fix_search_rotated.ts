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

// Every array a case hands over counts how often its items are read. A
// search whose range stops shrinking reads forever, so after 10000 reads the
// case stops with an error instead of hanging the run.
const guard = (values: number[]): number[] => {
  let reads = 0;
  return new Proxy(values, {
    get(target, key, receiver) {
      if (typeof key === "string" && /^[0-9]+$/.test(key) && ++reads > 10000) {
        throw new Error("10000 reads and still going: the loop never ends");
      }
      return Reflect.get(target, key, receiver);
    },
  });
};

export function run(): [string, string, string][] {
  if (typeof solution.search !== "function") throw new Error("__signature_mismatch__");
  const search = (nums: number[], target: number) => attempt(() => solution.search(guard(nums), target));
  return [
    ["search([4, 5, 6, 7, 0, 1, 2], 0)", show(4), search([4, 5, 6, 7, 0, 1, 2], 0)],
    ["search([4, 5, 6, 7, 0, 1, 2], 6)", show(2), search([4, 5, 6, 7, 0, 1, 2], 6)],
    ["search([4, 5, 6, 7, 0, 1, 2], 3) -- not there", show(-1), search([4, 5, 6, 7, 0, 1, 2], 3)],
    ["search([1], 1)", show(0), search([1], 1)],
    ["search([3, 1], 1) -- mid is the left end", show(1), search([3, 1], 1)],
    ["search([5, 1, 3], 3)", show(2), search([5, 1, 3], 3)],
    ["search([1, 3], 3) -- not rotated", show(1), search([1, 3], 3)],
  ];
}
