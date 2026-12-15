export type Schema =
  | { type: "string"; optional?: boolean }
  | { type: "number"; optional?: boolean }
  | { type: "boolean"; optional?: boolean }
  | { type: "array"; items: Schema; optional?: boolean }
  | { type: "object"; properties: Record<string, Schema>; optional?: boolean };

export type Reason = "missing" | "wrong type" | "unexpected field";
export type ValidationError = { path: string; reason: Reason };

const matches: Record<Schema["type"], (v: unknown) => boolean> = {
  string: (v) => typeof v === "string",
  number: (v) => typeof v === "number",
  boolean: (v) => typeof v === "boolean",
  array: (v) => Array.isArray(v),
  object: (v) => typeof v === "object" && v !== null && !Array.isArray(v),
};

export function validate(value: unknown, schema: Schema): ValidationError[] {
  const errors: ValidationError[] = [];
  const stack: [unknown, Schema, string][] = [[value, schema, "$"]];
  while (stack.length > 0) {
    const [v, s, path] = stack.pop()!;
    if (!matches[s.type](v)) {
      errors.push({ path, reason: "wrong type" });
      continue;
    }
    if (s.type === "array") {
      (v as unknown[]).forEach((item, i) => stack.push([item, s.items, `${path}[${i}]`]));
    } else if (s.type === "object") {
      const record = v as Record<string, unknown>;
      const keys = new Set([...Object.keys(s.properties), ...Object.keys(record)]);
      for (const key of keys) {
        const child = Object.hasOwn(s.properties, key) ? s.properties[key] : undefined;
        const at = `${path}.${key}`;
        if (child === undefined) errors.push({ path: at, reason: "unexpected field" });
        else if (record[key] !== undefined) stack.push([record[key], child, at]);
        else if (!child.optional) errors.push({ path: at, reason: "missing" });
      }
    }
  }
  return errors;
}
