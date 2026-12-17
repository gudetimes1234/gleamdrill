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
  if (typeof solution.byTime !== "function") throw new Error("__signature_mismatch__");
  const { byTime } = solution;
  return [
    [
      "sorted by time",
      show(["e2", "e3", "e1"]),
      attempt(() => ids(byTime([ev("e1", "u1", "view", 30), ev("e2", "u1", "view", 10), ev("e3", "u2", "view", 20)]))),
    ],
    [
      "equal times keep arrival order",
      show(["a", "b"]),
      attempt(() => ids(byTime([ev("a", "u1", "view", 5), ev("b", "u2", "view", 5)]))),
    ],
    [
      "the events it was given keep their order",
      show(["e1", "e2"]),
      attempt(() => {
        const events = [ev("e1", "u1", "view", 30), ev("e2", "u1", "view", 10)];
        byTime(events);
        return ids(events);
      }),
    ],
    uses(/\.toSorted\s*\(/, ".toSorted"),
  ];
}
