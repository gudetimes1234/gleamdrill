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
// 20 piles of about a billion bananas, read through a Proxy that counts reads
// of the piles. Searching the speeds by halving reads every pile about
// ceil(log2 1e9) = 30 times; the budget is 20 * (30 + 4) = 680. Trying speeds
// one by one stops at a million reads.
const PILES = Array.from({ length: 20 }, (_, i) => 1000000000 - i * 7919);
const BUDGET = 680;
const CAP = 1000000;
function speedReads(h: number, expected: number): string {
  let reads = 0;
  const counted = new Proxy(PILES.slice(), {
    get(target, key, receiver) {
      if (typeof key === "string" && /^[0-9]+$/.test(key) && ++reads > CAP) throw new Error("__cap__");
      return Reflect.get(target, key, receiver);
    },
  });
  let found: unknown;
  try {
    found = solution.minEatingSpeed(counted, h);
  } catch (error) {
    if (error instanceof Error && error.message === "__cap__") return `more than ${CAP} reads`;
    throw error;
  }
  if (found !== expected) return `wrong answer: ${show(found)}`;
  return reads <= BUDGET ? `≤ ${BUDGET} reads` : `${reads} reads`;
}

export function run(): [string, string, string][] {
  if (typeof solution.minEatingSpeed !== "function") throw new Error("__signature_mismatch__");
  const speed = (piles: number[], h: number) => attempt(() => solution.minEatingSpeed(guard(piles), h));
  return [
    ["minEatingSpeed([3, 6, 7, 11], 8)", show(4), speed([3, 6, 7, 11], 8)],
    ["minEatingSpeed([30, 11, 23, 4, 20], 5) -- one hour per pile", show(30), speed([30, 11, 23, 4, 20], 5)],
    ["minEatingSpeed([30, 11, 23, 4, 20], 6)", show(23), speed([30, 11, 23, 4, 20], 6)],
    ["minEatingSpeed([1], 1)", show(1), speed([1], 1)],
    ["minEatingSpeed([4, 4, 4, 4], 4)", show(4), speed([4, 4, 4, 4], 4)],
    ["minEatingSpeed([1, 1, 1, 10], 4)", show(10), speed([1, 1, 1, 10], 4)],
    ["minEatingSpeed([9], 9) -- slowest possible", show(1), speed([9], 9)],
      ["follow-up: 20 piles of about a billion, 20 hours", show("≤ 680 reads"), attempt(() => speedReads(20, 1000000000))],
    ["follow-up: 20 piles of about a billion, 40 hours", show("≤ 680 reads"), attempt(() => speedReads(40, 500000000))],
    ["follow-up: 20 piles of about a billion, 1000 hours", show("≤ 680 reads"), attempt(() => speedReads(1000, 20000000))],
  ];
}
