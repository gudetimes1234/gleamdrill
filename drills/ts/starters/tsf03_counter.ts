export type Counter = { next(): number; peek(): number; reset(): void };

// Practise: a closure. Variables declared inside makeCounter stay alive for
// the functions it returns, and each call to makeCounter gets its own.
// Then try it again as a class with private #fields.
export function makeCounter(start = 0, step = 1): Counter {
  // todo
  return { next: () => 0, peek: () => 0, reset: () => {} };
}
