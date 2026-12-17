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
  if (typeof solution.searchInsert !== "function") throw new Error("__signature_mismatch__");
  const insert = (nums: number[], target: number) => attempt(() => solution.searchInsert(guard(nums), target));
  return [
    ["searchInsert([1, 3, 5, 6], 5) -- found", show(2), insert([1, 3, 5, 6], 5)],
    ["searchInsert([1, 3, 5, 6], 2)", show(1), insert([1, 3, 5, 6], 2)],
    ["searchInsert([1, 3, 5, 6], 0) -- before everything", show(0), insert([1, 3, 5, 6], 0)],
    ["searchInsert([1, 3, 5, 6], 7) -- after everything", show(4), insert([1, 3, 5, 6], 7)],
    ["searchInsert([1], 2)", show(1), insert([1], 2)],
    ["searchInsert([], 4) -- an empty list", show(0), insert([], 4)],
  ];
}
