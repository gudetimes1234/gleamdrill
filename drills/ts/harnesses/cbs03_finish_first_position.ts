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
  if (typeof solution.firstPosition !== "function") throw new Error("__signature_mismatch__");
  const first = (nums: number[], target: number) => attempt(() => solution.firstPosition(guard(nums), target));
  return [
    ["firstPosition([5, 7, 7, 8, 8, 10], 8)", show(3), first([5, 7, 7, 8, 8, 10], 8)],
    ["firstPosition([5, 7, 7, 8, 8, 10], 7)", show(1), first([5, 7, 7, 8, 8, 10], 7)],
    ["firstPosition([2, 2, 2, 2], 2) -- every item matches", show(0), first([2, 2, 2, 2], 2)],
    ["firstPosition([5, 7, 7, 8, 8, 10], 6) -- not there", show(-1), first([5, 7, 7, 8, 8, 10], 6)],
    ["firstPosition([5, 7, 7, 8, 8, 10], 11) -- bigger than everything", show(-1), first([5, 7, 7, 8, 8, 10], 11)],
    ["firstPosition([1, 3], 3)", show(1), first([1, 3], 3)],
    ["firstPosition([], 0)", show(-1), first([], 0)],
  ];
}
