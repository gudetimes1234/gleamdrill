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

const T = 1767603600000;
const ev = (insert_id: string | undefined, time: number, user_id = "u1", event_type = "view_item"): Event =>
  insert_id === undefined ? { user_id, event_type, time } : { user_id, event_type, time, insert_id };

export function run(): [string, string, string][] {
  if (typeof solution.dedupe !== "function") throw new Error("__signature_mismatch__");
  const { dedupe } = solution;
  const a = ev("a", T);
  const b = ev("b", T + 1000, "u2", "add_to_cart");
  const c = ev("c", T + 2000);
  const aRetry = ev("a", T + 5000);
  const bare = ev(undefined, T + 3000);
  const unchanged = () => {
    const input = [a, aRetry, bare, b, ev("b", T + 9000)];
    const before = JSON.stringify(input);
    dedupe(input);
    return JSON.stringify(input) === before ? "unchanged" : "changed";
  };
  const fresh = () => {
    const input = [a, b, c];
    return dedupe(input) === input ? "same array" : "new array";
  };
  return [
    ["no events", show([]), attempt(() => dedupe([]))],
    ["one event", show([a]), attempt(() => dedupe([a]))],
    ["no repeats keeps everything in order", show([a, b, c]), attempt(() => dedupe([a, b, c]))],
    ["a retry is dropped", show([a, b]), attempt(() => dedupe([a, b, { ...a }]))],
    ["the first copy wins even when the retry differs", show([a, b]), attempt(() => dedupe([a, b, aRetry]))],
    ["three copies keep one", show([b, a]), attempt(() => dedupe([b, a, { ...a }, { ...b }, aRetry]))],
    ["arrival order is kept, not time order", show([c, a, b]), attempt(() => dedupe([c, a, b, { ...c }]))],
    ["an event with no insert_id is always kept", show([bare, a, { ...bare }]), attempt(() => dedupe([bare, a, { ...bare }, { ...a }]))],
    ["only no-insert_id events", show([bare, bare, bare]), attempt(() => dedupe([bare, bare, bare]))],
    ["returns a new array", show("new array"), attempt(fresh)],
    ["does not change the input", show("unchanged"), attempt(unchanged)],
  ];
}
