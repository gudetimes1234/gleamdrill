// A schema is a type, plus `items` for an array and `properties` for an
// object. Every property is required unless its schema says optional: true.
export type Schema =
  | { type: "string"; optional?: boolean }
  | { type: "number"; optional?: boolean }
  | { type: "boolean"; optional?: boolean }
  | { type: "array"; items: Schema; optional?: boolean }
  | { type: "object"; properties: Record<string, Schema>; optional?: boolean };

export type Reason = "missing" | "wrong type" | "unexpected field";
export type ValidationError = { path: string; reason: Reason }; // path like "$.user.tags[2]"

export function validate(value: unknown, schema: Schema): ValidationError[] {
  // todo
  return [];
}
