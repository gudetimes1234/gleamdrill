export type Command =
  | { kind: "move"; dx: number; dy: number }
  | { kind: "say"; text: string }
  | { kind: "quit" };

// Practise: rest destructuring (const [word, ...args] = ...), switch,
// a discriminated union, and throw new Error(...).
export function parse(line: string): Command {
  // todo
  return { kind: "quit" };
}
