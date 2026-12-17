import * as solution from "./solution";

type Event = { user_id: string; event_type: string; time: number; insert_id?: string };
type Session = { userId: string; start: number; end: number; count: number };

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// Times are minutes after a fixed instant; the gap is 30 minutes.
const T = 1767603600000;
const MIN = 60000;
const GAP = 30 * MIN;
const at = (minutes: number) => T + minutes * MIN;

// "u1@0 u1@10 u2@5" is u1 at minute 0, u1 at minute 10, u2 at minute 5.
const events = (spec: string): Event[] =>
  spec.split(" ").filter(Boolean).map((part, i) => {
    const [user_id, minutes] = part.split("@");
    return { user_id, event_type: "view_item", time: at(Number(minutes)), insert_id: `e${i}` };
  });

const session = (userId: string, start: number, end: number, count: number): Session => ({
  userId,
  start: at(start),
  end: at(end),
  count,
});

// Key order is not part of the answer: rebuild each session in one order.
const tidy = (out: unknown) =>
  Array.isArray(out)
    ? out.map((s) => ({ userId: s?.userId, start: s?.start, end: s?.end, count: s?.count }))
    : out;

export function run(): [string, string, string][] {
  if (typeof solution.sessions !== "function") throw new Error("__signature_mismatch__");
  const split = (spec: string, gapMs = GAP) => () => tidy(solution.sessions(events(spec), gapMs));
  const unchanged = () => {
    const input = events("u2@40 u1@0 u2@0 u1@90 u1@10");
    const before = JSON.stringify(input);
    solution.sessions(input, GAP);
    return JSON.stringify(input) === before ? "unchanged" : "changed";
  };
  const exactlyOver = () => {
    const input: Event[] = [
      { user_id: "u1", event_type: "view_item", time: T },
      { user_id: "u1", event_type: "view_item", time: T + GAP + 1 },
    ];
    return tidy(solution.sessions(input, GAP));
  };
  return [
    ["no events", show([]), attempt(split(""))],
    ["one event is a session that starts and ends at once", show([session("u1", 0, 0, 1)]), attempt(split("u1@0"))],
    ["events close together are one session", show([session("u1", 0, 25, 3)]), attempt(split("u1@0 u1@10 u1@25"))],
    ["a long gap starts a new session", show([session("u1", 0, 10, 2), session("u1", 50, 50, 1)]), attempt(split("u1@0 u1@10 u1@50"))],
    ["a gap of exactly gapMs stays in the session", show([session("u1", 0, 30, 2)]), attempt(split("u1@0 u1@30"))],
    ["one ms over gapMs splits", show([{ userId: "u1", start: T, end: T, count: 1 }, { userId: "u1", start: T + GAP + 1, end: T + GAP + 1, count: 1 }]), attempt(exactlyOver)],
    ["the gap is from the previous event, not the session start", show([session("u1", 0, 60, 4)]), attempt(split("u1@0 u1@20 u1@40 u1@60"))],
    ["out-of-order times are sorted first", show([session("u1", 0, 20, 3), session("u1", 100, 110, 2)]), attempt(split("u1@110 u1@20 u1@0 u1@100 u1@10"))],
    ["two events at the same time both count", show([session("u1", 5, 5, 2)]), attempt(split("u1@5 u1@5"))],
    ["each user has their own sessions, sorted by user id", show([session("a", 0, 10, 2), session("b", 0, 0, 1), session("c", 0, 0, 1)]), attempt(split("c@0 b@0 a@10 a@0"))],
    ["interleaved users do not share a session", show([session("u1", 0, 60, 3), session("u2", 15, 15, 1), session("u2", 100, 100, 1)]), attempt(split("u1@0 u2@15 u1@30 u1@60 u2@100"))],
    ["does not change the input", show("unchanged"), attempt(unchanged)],
  ];
}
