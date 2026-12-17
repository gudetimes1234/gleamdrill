// A gate's rules are checked in order. A rule matches when every one of its
// conditions holds for the user; a missing attribute never holds. The first
// matching rule decides: the user is in when
//   hash(gate.salt + user.userId) % 10000 < passPercentage * 100
// and out otherwise, with that rule's id either way. No rule matches: off,
// with ruleId "default". `hash` is given to you; do not write your own.
export type Value = string | number | boolean;
export type Condition =
  | { field: string; op: "eq"; value: Value }
  | { field: string; op: "in"; values: Value[] }
  | { field: string; op: "gte"; value: number };
export type Rule = { id: string; conditions: Condition[]; passPercentage: number }; // 0 to 100
export type Gate = { name: string; salt: string; rules: Rule[] };
export type User = { userId: string; attributes: Record<string, Value> };
export type Evaluation = { value: boolean; ruleId: string };

export function evaluate(gate: Gate, user: User, hash: (input: string) => number): Evaluation {
  // todo
  return { value: false, ruleId: "default" };
}
