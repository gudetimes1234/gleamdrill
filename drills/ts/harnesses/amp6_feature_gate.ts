import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// FNV-1a, 32-bit: deterministic, unsigned, and the same in every browser.
export function fnv1a(input: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h;
}

type Gate = solution.Gate;
type User = solution.User;
const user = (userId: string, attributes: User["attributes"] = {}): User => ({ userId, attributes });
const gate = (rules: solution.Rule[], salt = "s1"): Gate => ({ name: "new_checkout", salt, rules });

const employees: solution.Rule = {
  id: "employees",
  conditions: [{ field: "email_domain", op: "eq", value: "amplitude.com" }],
  passPercentage: 100,
};
const beta: solution.Rule = {
  id: "beta_countries",
  conditions: [{ field: "country", op: "in", values: ["NZ", "CA"] }],
  passPercentage: 100,
};
const bigSpenders: solution.Rule = {
  id: "big_spenders",
  conditions: [{ field: "lifetime_spend", op: "gte", value: 1000 }],
  passPercentage: 100,
};
const everyone = (passPercentage: number): solution.Rule => ({ id: "everyone", conditions: [], passPercentage });

export function run(): [string, string, string][] {
  if (typeof solution.evaluate !== "function") throw new Error("__signature_mismatch__");
  const ev = (g: Gate, u: User) => () => solution.evaluate(g, u, fnv1a);
  const halfIn = () => {
    const g = gate([everyone(50)]);
    let passed = 0;
    for (let i = 0; i < 1000; i++) if (solution.evaluate(g, user(`user-${i}`), fnv1a).value) passed++;
    return passed;
  };
  return [
    ["no rules: off by default", show({ value: false, ruleId: "default" }), attempt(ev(gate([]), user("u1")))],
    ["eq matches", show({ value: true, ruleId: "employees" }), attempt(ev(gate([employees]), user("u1", { email_domain: "amplitude.com" })))],
    ["eq is strict: 1 is not \"1\"", show({ value: false, ruleId: "default" }), attempt(ev(
      gate([{ id: "r", conditions: [{ field: "plan", op: "eq", value: 1 }], passPercentage: 100 }]),
      user("u1", { plan: "1" }),
    ))],
    ["in matches one of the list", show({ value: true, ruleId: "beta_countries" }), attempt(ev(gate([beta]), user("u1", { country: "CA" })))],
    ["gte includes the boundary", show({ value: true, ruleId: "big_spenders" }), attempt(ev(gate([bigSpenders]), user("u1", { lifetime_spend: 1000 })))],
    ["gte below the boundary falls through", show({ value: false, ruleId: "default" }), attempt(ev(gate([bigSpenders]), user("u1", { lifetime_spend: 999 })))],
    ["gte on a string never holds", show({ value: false, ruleId: "default" }), attempt(ev(gate([bigSpenders]), user("u1", { lifetime_spend: "5000" })))],
    ["a missing attribute does not match", show({ value: false, ruleId: "default" }), attempt(ev(gate([employees, beta]), user("u1", { plan: "pro" })))],
    ["all conditions must hold", show({ value: false, ruleId: "default" }), attempt(ev(
      gate([{ id: "both", conditions: [...beta.conditions, ...bigSpenders.conditions], passPercentage: 100 }]),
      user("u1", { country: "NZ", lifetime_spend: 10 }),
    ))],
    ["first matching rule wins", show({ value: true, ruleId: "employees" }), attempt(ev(
      gate([employees, beta]),
      user("u1", { email_domain: "amplitude.com", country: "NZ" }),
    ))],
    ["no match falls through to the next rule", show({ value: true, ruleId: "beta_countries" }), attempt(ev(
      gate([employees, beta]),
      user("u1", { email_domain: "gmail.com", country: "NZ" }),
    ))],
    ["0% rollout: matched, but off", show({ value: false, ruleId: "everyone" }), attempt(ev(gate([everyone(0)]), user("u1")))],
    ["100% rollout: on for everyone", show([true, true, true]), attempt(() =>
      ["a", "b", "c"].map((id) => solution.evaluate(gate([everyone(100)]), user(id), fnv1a).value),
    )],
    ["a rule that matches but rolls out off does not fall through", show({ value: false, ruleId: "everyone" }), attempt(ev(
      gate([everyone(0), employees]),
      user("u1", { email_domain: "amplitude.com" }),
    ))],
    ["empty conditions match everyone", show("everyone"), attempt(() => solution.evaluate(gate([everyone(37)]), user("anyone"), fnv1a).ruleId)],
    ["the bucket uses salt + userId", show([true, false]), attempt(() => [
      // fnv1a("s1u3") % 10000 is 293 (inside 20%), fnv1a("s1u1") % 10000 is 5055.
      solution.evaluate(gate([everyone(20)]), user("u3"), fnv1a).value,
      solution.evaluate(gate([everyone(20)]), user("u1"), fnv1a).value,
    ])],
    ["stable: same user, same answer, every call", show(true), attempt(() => {
      const g = gate([everyone(50)]);
      const first = solution.evaluate(g, user("u42"), fnv1a);
      for (let i = 0; i < 20; i++) if (show(solution.evaluate(g, user("u42"), fnv1a)) !== show(first)) return false;
      return true;
    })],
    ["50% of 1000 users is about half, and exactly the same half each run", show(HALF), attempt(halfIn)],
  ];
}

// Worked out once with this fnv1a; any correct evaluate gets the same count.
const HALF = 501;
