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

// The style checks read the exported code with its comments taken out. Bun
// and Sucrase reprint some syntax (`new Map()` can come back as `new Map`,
// `??` as `_nullishCoalesce(`), so the patterns allow for both.
const code = Object.values(solution)
  .filter((value) => typeof value === "function")
  .map(String)
  .join("\n")
  .replace(/\/\*[\s\S]*?\*\//g, "")
  .replace(/\/\/.*$/gm, "");
const uses = (pattern: RegExp, what: string): [string, string, string] => [
  `style: uses ${what}`,
  "yes",
  pattern.test(code) ? "yes" : "no",
];
const avoids = (pattern: RegExp, what: string): [string, string, string] => [
  `style: no ${what}`,
  "yes",
  pattern.test(code) ? "no" : "yes",
];

const ev = (insert_id: string, user_id: string, event_type: string, time: number) => ({ user_id, event_type, time, insert_id });
const ids = (events: unknown) => (events as { insert_id: string }[]).map((event) => event.insert_id);

export function run(): [string, string, string][] {
  if (typeof solution.countUsers !== "function") throw new Error("__signature_mismatch__");
  const { countUsers } = solution;
  return [
    ["it returns a Map", show(true), attempt(() => countUsers([]) instanceof Map)],
    [
      "u1 twice, u2 once, in first-seen order",
      show([["u1", 2], ["u2", 1]]),
      attempt(() => [...countUsers([ev("e1", "u1", "view", 1), ev("e2", "u2", "view", 2), ev("e3", "u1", "buy", 3)])]),
    ],
    ["no events give an empty Map", show([]), attempt(() => [...countUsers([])])],
    uses(/\?\?\s*0|_nullishCoalesce\(/, "?? 0"),
  ];
}
