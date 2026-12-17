import * as solution from "./solution";

type Event = { user_id: string; event_type: string; time: number; insert_id?: string };

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// "u1:view u2:cart" is u1 did view_item, then u2 did add_to_cart, a minute apart.
const types: Record<string, string> = { view: "view_item", cart: "add_to_cart", buy: "checkout" };
const events = (spec: string): Event[] =>
  spec.split(" ").filter(Boolean).map((part, i) => {
    const [user_id, short] = part.split(":");
    return { user_id, event_type: types[short] ?? short, time: 1767603600000 + i * 60000, insert_id: `e${i}` };
  });

export function run(): [string, string, string][] {
  if (typeof solution.countByUser !== "function") throw new Error("__signature_mismatch__");
  const count = (spec: string, eventType?: string) => () => solution.countByUser(events(spec), eventType);
  const unchanged = () => {
    const input = events("u2:view u1:cart u2:buy u1:view");
    const before = JSON.stringify(input);
    solution.countByUser(input, "view_item");
    solution.countByUser(input, undefined);
    return JSON.stringify(input) === before ? "unchanged" : "changed";
  };
  return [
    ["no events", show([]), attempt(count(""))],
    ["one event", show([["u1", 1]]), attempt(count("u1:view"))],
    ["no event type counts every type", show([["u1", 3], ["u2", 1]]), attempt(count("u1:view u1:cart u2:view u1:buy"))],
    ["only the given event type", show([["u2", 2], ["u1", 1]]), attempt(count("u1:view u2:view u1:cart u2:view u2:cart", "view_item"))],
    ["a user with none of that type is left out", show([["u1", 1]]), attempt(count("u1:buy u2:view u2:cart", "checkout"))],
    ["a type nobody did gives an empty list", show([]), attempt(count("u1:view u2:cart", "refund"))],
    ["most events first", show([["u3", 3], ["u1", 2], ["u2", 1]]), attempt(count("u1:view u2:view u3:view u1:view u3:view u3:view"))],
    ["a tie goes to the smaller user id", show([["a", 2], ["b", 2], ["c", 1]]), attempt(count("c:view b:view b:view a:view a:view"))],
    ["ties sort below bigger counts", show([["z", 3], ["m", 1], ["n", 1]]), attempt(count("n:view z:view m:view z:view z:view"))],
    ["does not change the input", show("unchanged"), attempt(unchanged)],
  ];
}
