export type Value = string | number | boolean;
export type Condition =
  | { field: string; op: "eq"; value: Value }
  | { field: string; op: "in"; values: Value[] }
  | { field: string; op: "gte"; value: number };
export type Rule = { id: string; conditions: Condition[]; passPercentage: number };
export type Gate = { name: string; salt: string; rules: Rule[] };
export type User = { userId: string; attributes: Record<string, Value> };
export type Evaluation = { value: boolean; ruleId: string };

type Op = Condition["op"];
// One entry per operator: adding "lt" or "contains" is a line here, and
// TypeScript refuses to compile until every operator has one.
const OPERATORS: { [K in Op]: (actual: Value, c: Extract<Condition, { op: K }>) => boolean } = {
  eq: (actual, c) => actual === c.value,
  in: (actual, c) => c.values.includes(actual),
  gte: (actual, c) => typeof actual === "number" && actual >= c.value,
};

const holds = (user: User) => (c: Condition) =>
  Object.hasOwn(user.attributes, c.field) &&
  (OPERATORS[c.op] as (a: Value, c: Condition) => boolean)(user.attributes[c.field], c);

export function evaluate(gate: Gate, user: User, hash: (input: string) => number): Evaluation {
  const rule = gate.rules.find((r) => r.conditions.every(holds(user)));
  if (rule === undefined) return { value: false, ruleId: "default" };
  const inRollout = hash(gate.salt + user.userId) % 10000 < rule.passPercentage * 100;
  return { value: inRollout, ruleId: rule.id };
}
