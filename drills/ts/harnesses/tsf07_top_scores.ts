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

const roster = () => [
  { name: "Dan", score: 10 },
  { name: "Ana", score: 9 },
  { name: "Cat", score: 100 },
  { name: "Ben", score: 10 },
];

export function run(): [string, string, string][] {
  if (typeof solution.top !== "function") throw new Error("__signature_mismatch__");
  const { top } = solution;
  return [
    ["the top 1", show([{ name: "Cat", score: 100 }]), attempt(() => top(roster(), 1))],
    [
      "scores compare as numbers, ties go in name order",
      show([{ name: "Cat", score: 100 }, { name: "Ben", score: 10 }, { name: "Dan", score: 10 }]),
      attempt(() => top(roster(), 3)),
    ],
    [
      "n bigger than the list gives everyone",
      show([
        { name: "Cat", score: 100 },
        { name: "Ben", score: 10 },
        { name: "Dan", score: 10 },
        { name: "Ana", score: 9 },
      ]),
      attempt(() => top(roster(), 10)),
    ],
    ["n of 0", show([]), attempt(() => top(roster(), 0))],
    ["a negative n", show([]), attempt(() => top(roster(), -1))],
    ["no players", show([]), attempt(() => top([], 3))],
    [
      "does not reorder the input",
      show(["Dan", "Ana", "Cat", "Ben"]),
      attempt(() => {
        const players = roster();
        top(players, 2);
        return players.map((p) => p.name);
      }),
    ],
  ];
}
