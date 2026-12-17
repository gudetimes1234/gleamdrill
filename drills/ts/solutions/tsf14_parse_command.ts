export type Command =
  | { kind: "move"; dx: number; dy: number }
  | { kind: "say"; text: string }
  | { kind: "quit" };

function wholeNumber(text: string, line: string): number {
  const n = Number(text);
  if (!Number.isInteger(n)) throw new Error(`bad command: ${line}`);
  return n;
}

// Split into a word and its arguments, then one case per command.
export function parse(line: string): Command {
  const [word, ...args] = line.trim().split(/\s+/);
  switch (word.toLowerCase()) {
    case "move":
      if (args.length !== 2) break;
      return { kind: "move", dx: wholeNumber(args[0], line), dy: wholeNumber(args[1], line) };
    case "say":
      if (args.length === 0) break;
      return { kind: "say", text: args.join(" ") };
    case "quit":
      if (args.length !== 0) break;
      return { kind: "quit" };
  }
  throw new Error(`bad command: ${line}`);
}
