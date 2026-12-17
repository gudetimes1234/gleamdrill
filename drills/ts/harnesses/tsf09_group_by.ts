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
  if (typeof solution.groupBy !== "function") throw new Error("__signature_mismatch__");
  const { groupBy } = solution;
  return [
    ["no items", show({}), attempt(() => groupBy([], (x: string) => x))],
    [
      "words by first letter",
      show({ a: ["apple", "avocado"], b: ["banana"] }),
      attempt(() => groupBy(["apple", "banana", "avocado"], (w) => w[0])),
    ],
    [
      "keys come in the order first seen",
      show({ odd: [1, 3], even: [2, 4] }),
      attempt(() => groupBy([1, 2, 3, 4], (n) => (n % 2 === 0 ? "even" : "odd"))),
    ],
    [
      "objects by a field",
      show({ ios: [{ id: 1, os: "ios" }, { id: 3, os: "ios" }], web: [{ id: 2, os: "web" }] }),
      attempt(() =>
        groupBy(
          [
            { id: 1, os: "ios" },
            { id: 2, os: "web" },
            { id: 3, os: "ios" },
          ],
          (u) => u.os,
        ),
      ),
    ],
    [
      "a key called constructor",
      show({ constructor: ["constructor"], toString: ["toString"] }),
      attempt(() => groupBy(["constructor", "toString"], (w) => w)),
    ],
  ];
}
