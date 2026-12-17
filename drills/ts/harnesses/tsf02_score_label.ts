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
  if (typeof solution.label !== "function") throw new Error("__signature_mismatch__");
  const { label } = solution;
  const cases: [number, string][] = [
    [-1, "invalid"],
    [101, "invalid"],
    [50.5, "invalid"],
    [NaN, "invalid"],
    [0, "fail"],
    [49, "fail"],
    [50, "pass"],
    [79, "pass"],
    [80, "distinction"],
    [100, "distinction"],
  ];
  return cases.map(([score, want]): [string, string, string] => [
    `label(${score})`,
    show(want),
    attempt(() => label(score)),
  ]);
}
