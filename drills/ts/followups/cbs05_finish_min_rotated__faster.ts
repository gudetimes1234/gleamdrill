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

// --- follow-up: a read budget ---------------------------------------------------
// 100000 items, read through a Proxy that counts reads of the items. Halving
// the range reads about 2 items a step for 17 steps; the budget is
// 4 * ceil(log2 n) + 8 = 76. A search that never ends stops at a million reads.
const BIG = 100000;
const BUDGET = 76;
const rotatedBy = (shift: number) => Array.from({ length: BIG }, (_, i) => (i + shift) % BIG);
function minReads(nums: number[]): string {
  let reads = 0;
  const counted = new Proxy(nums, {
    get(target, key, receiver) {
      if (typeof key === "string" && /^[0-9]+$/.test(key) && ++reads > 10 * BIG) {
        throw new Error("stopped after a million reads");
      }
      return Reflect.get(target, key, receiver);
    },
  });
  const found = solution.findMin(counted);
  if (found !== 0) return `wrong answer: ${show(found)}`;
  return reads <= BUDGET ? `≤ ${BUDGET} reads` : `${reads} reads`;
}

export function run(): [string, string, string][] {
  if (typeof solution.findMin !== "function") throw new Error("__signature_mismatch__");
  const min = (nums: number[]) => attempt(() => solution.findMin(guard(nums)));
  return [
    ["findMin([3, 4, 5, 1, 2])", show(1), min([3, 4, 5, 1, 2])],
    ["findMin([4, 5, 6, 7, 0, 1, 2])", show(0), min([4, 5, 6, 7, 0, 1, 2])],
    ["findMin([11, 13, 15, 17]) -- not rotated", show(11), min([11, 13, 15, 17])],
    ["findMin([2, 1])", show(1), min([2, 1])],
    ["findMin([5, 1, 2, 3, 4]) -- the drop right after the first item", show(1), min([5, 1, 2, 3, 4])],
    ["findMin([7]) -- one item", show(7), min([7])],
      ["follow-up: findMin on 100000 items, the drop near the end", show("≤ 76 reads"), attempt(() => minReads(rotatedBy(3)))],
    ["follow-up: findMin on 100000 items, the drop in the middle", show("≤ 76 reads"), attempt(() => minReads(rotatedBy(50000)))],
    ["follow-up: findMin on 100000 items, not rotated", show("≤ 76 reads"), attempt(() => minReads(rotatedBy(0)))],
  ];
}
