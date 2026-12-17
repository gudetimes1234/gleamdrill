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
  ];
}
