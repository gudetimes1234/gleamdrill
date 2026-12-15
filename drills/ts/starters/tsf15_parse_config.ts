export type Config = { host: string; port: number; debug: boolean };
export type Result = { ok: true; config: Config } | { ok: false; error: string };

// Practise: try/catch around JSON.parse, narrowing `unknown` with typeof and
// Array.isArray, a result union, and guard clauses that return early.
export function parseConfig(json: string): Result {
  // todo
  return { ok: false, error: "invalid JSON" };
}
