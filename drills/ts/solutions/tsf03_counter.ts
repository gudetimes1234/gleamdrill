export type Counter = { next(): number; peek(): number; reset(): void };

// A closure: `value` belongs to this one call of makeCounter, and the three
// functions it returns keep it alive.
export function makeCounter(start = 0, step = 1): Counter {
  let value = start;
  return {
    next() {
      value += step;
      return value;
    },
    peek: () => value,
    reset() {
      value = start;
    },
  };
}
