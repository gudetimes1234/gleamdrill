export type Schema =
  | { type: "string"; optional?: boolean }
  | { type: "number"; optional?: boolean }
  | { type: "boolean"; optional?: boolean }
  | { type: "array"; items: Schema; optional?: boolean }
  | { type: "object"; properties: Record<string, Schema>; optional?: boolean };

export type Reason = "missing" | "wrong type" | "unexpected field";
export type ValidationError = { path: string; reason: Reason };

function typeOf(value: unknown): string {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  return typeof value;
}

export function validate(value: unknown, schema: Schema): ValidationError[] {
  const errors: ValidationError[] = [];
  check(value, schema, "$", errors);
  return errors;
}

function check(value: unknown, schema: Schema, path: string, errors: ValidationError[]): void {
  if (typeOf(value) !== schema.type) {
    errors.push({ path, reason: "wrong type" });
    return;
  }
  if (schema.type === "array") {
    (value as unknown[]).forEach((item, i) => check(item, schema.items, `${path}[${i}]`, errors));
  } else if (schema.type === "object") {
    const record = value as Record<string, unknown>;
    for (const [key, child] of Object.entries(schema.properties)) {
      if (record[key] === undefined) {
        if (!child.optional) errors.push({ path: `${path}.${key}`, reason: "missing" });
      } else {
        check(record[key], child, `${path}.${key}`, errors);
      }
    }
    for (const key of Object.keys(record)) {
      if (!Object.hasOwn(schema.properties, key)) errors.push({ path: `${path}.${key}`, reason: "unexpected field" });
    }
  }
}
