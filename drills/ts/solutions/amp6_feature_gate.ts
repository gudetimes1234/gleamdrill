export type Value = string | number | boolean;
export type Condition =
  | { field: string; op: "eq"; value: Value }
  | { field: string; op: "in"; values: Value[] }
  | { field: string; op: "gte"; value: number };
export type Rule = { id: string; conditions: Condition[]; passPercentage: number };
export type Gate = { name: string; salt: string; rules: Rule[] };
export type User = { userId: string; attributes: Record<string, Value> };
export type Evaluation = { value: boolean; ruleId: string };

function holds(condition: Condition, user: User): boolean {
  if (!Object.hasOwn(user.attributes, condition.field)) return false;
  const actual = user.attributes[condition.field];
  switch (condition.op) {
    case "eq":
      return actual === condition.value;
    case "in":
      return condition.values.includes(actual);
    case "gte":
      return typeof actual === "number" && actual >= condition.value;
  }
}

export function evaluate(gate: Gate, user: User, hash: (input: string) => number): Evaluation {
  for (const rule of gate.rules) {
    if (!rule.conditions.every((c) => holds(c, user))) continue;
    // The first rule whose conditions match decides, pass or fail: a user
    // outside this rule's rollout does not fall through to the next rule.
    const bucket = hash(gate.salt + user.userId) % 10000;
    return { value: bucket < rule.passPercentage * 100, ruleId: rule.id };
  }
  return { value: false, ruleId: "default" };
}
