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
  if (typeof solution.makeCounter !== "function") throw new Error("__signature_mismatch__");
  const { makeCounter } = solution;
  return [
    [
      "next() counts up from 0 by 1",
      show([1, 2, 2]),
      attempt(() => {
        const c = makeCounter();
        return [c.next(), c.next(), c.peek()];
      }),
    ],
    [
      "peek() does not move it",
      show([3, 3, 4]),
      attempt(() => {
        const c = makeCounter(3);
        return [c.peek(), c.peek(), c.next()];
      }),
    ],
    [
      "a start and a step",
      show([15, 20]),
      attempt(() => {
        const c = makeCounter(10, 5);
        return [c.next(), c.next()];
      }),
    ],
    [
      "a negative step",
      show([-2, -4]),
      attempt(() => {
        const c = makeCounter(0, -2);
        return [c.next(), c.next()];
      }),
    ],
    [
      "reset() goes back to the start",
      show([0, 8]),
      attempt(() => {
        const c = makeCounter();
        c.next();
        c.next();
        c.reset();
        const d = makeCounter(7);
        d.next();
        d.next();
        d.reset();
        return [c.peek(), d.next()];
      }),
    ],
    [
      "two counters never share a value",
      show([2, 1]),
      attempt(() => {
        const a = makeCounter();
        const b = makeCounter();
        a.next();
        a.next();
        b.next();
        return [a.peek(), b.peek()];
      }),
    ],
  ];
}
