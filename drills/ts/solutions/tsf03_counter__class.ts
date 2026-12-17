export type Counter = { next(): number; peek(): number; reset(): void };

// The same state in private #fields that nothing outside the class can reach.
class StepCounter implements Counter {
  readonly #start: number;
  readonly #step: number;
  #value: number;

  constructor(start: number, step: number) {
    this.#start = start;
    this.#step = step;
    this.#value = start;
  }

  next(): number {
    this.#value += this.#step;
    return this.#value;
  }

  peek(): number {
    return this.#value;
  }

  reset(): void {
    this.#value = this.#start;
  }
}

export function makeCounter(start = 0, step = 1): Counter {
  return new StepCounter(start, step);
}
