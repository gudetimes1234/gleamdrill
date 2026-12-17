export type Config = { host: string; port: number; debug: boolean };
export type Result = { ok: true; config: Config } | { ok: false; error: string };

type Rule = { field: keyof Config; fallback?: unknown; valid: (value: unknown) => boolean };

// One row per field, checked in this order; the first failure wins.
const RULES: Rule[] = [
  { field: "host", fallback: "localhost", valid: (v) => typeof v === "string" && v !== "" },
  {
    field: "port",
    valid: (v) => typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 65535,
  },
  { field: "debug", fallback: false, valid: (v) => typeof v === "boolean" },
];

function readJson(json: string): { ok: true; value: unknown } | { ok: false } {
  try {
    return { ok: true, value: JSON.parse(json) };
  } catch {
    return { ok: false };
  }
}

export function parseConfig(json: string): Result {
  const parsed = readJson(json);
  if (!parsed.ok) return { ok: false, error: "invalid JSON" };
  const data = parsed.value;
  if (typeof data !== "object" || data === null || Array.isArray(data)) {
    return { ok: false, error: "not an object" };
  }
  const record = data as Record<string, unknown>;
  const config: Record<string, unknown> = {};
  for (const { field, fallback, valid } of RULES) {
    const value = record[field] === undefined ? fallback : record[field];
    if (!valid(value)) return { ok: false, error: `bad ${field}` };
    config[field] = value;
  }
  return { ok: true, config: config as Config };
}
