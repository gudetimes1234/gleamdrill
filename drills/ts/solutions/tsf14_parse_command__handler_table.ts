export type Command =
  | { kind: "move"; dx: number; dy: number }
  | { kind: "say"; text: string }
  | { kind: "quit" };

// Each handler returns a Command, or null when the arguments are wrong.
type Handler = (args: string[]) => Command | null;

const HANDLERS: Record<string, Handler> = {
  move: (args) => {
    if (args.length !== 2) return null;
    const [dx, dy] = args.map(Number);
    return Number.isInteger(dx) && Number.isInteger(dy) ? { kind: "move", dx, dy } : null;
  },
  say: (args) => (args.length > 0 ? { kind: "say", text: args.join(" ") } : null),
  quit: (args) => (args.length === 0 ? { kind: "quit" } : null),
};

export function parse(line: string): Command {
  const [word, ...args] = line.trim().split(/\s+/);
  const name = word.toLowerCase();
  // hasOwn, or "toString" would find a function every object inherits.
  const handler = Object.hasOwn(HANDLERS, name) ? HANDLERS[name] : undefined;
  const command = handler ? handler(args) : null;
  if (command === null) throw new Error(`bad command: ${line}`);
  return command;
}
