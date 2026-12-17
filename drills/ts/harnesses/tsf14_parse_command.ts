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

// Any Error counts: the message wording is up to you.
function outcome(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return error instanceof Error ? "throws an Error" : `threw ${error}`;
  }
}

export function run(): [string, string, string][] {
  if (typeof solution.parse !== "function") throw new Error("__signature_mismatch__");
  const { parse } = solution;
  const ok: [string, unknown][] = [
    ["move 2 -1", { kind: "move", dx: 2, dy: -1 }],
    ["  MOVE 0 0  ", { kind: "move", dx: 0, dy: 0 }],
    ["say hello   world", { kind: "say", text: "hello world" }],
    ["quit", { kind: "quit" }],
    ["Quit", { kind: "quit" }],
  ];
  const bad = ["", "   ", "jump", "move 1", "move 1.5 2", "move a b", "say", "quit now", "toString"];
  return [
    ...ok.map(([line, want]): [string, string, string] => [`"${line}"`, show(want), outcome(() => parse(line))]),
    ...bad.map((line): [string, string, string] => [`"${line}" is rejected`, "throws an Error", outcome(() => parse(line))]),
  ];
}
