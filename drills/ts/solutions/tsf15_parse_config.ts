export type Config = { host: string; port: number; debug: boolean };
export type Result = { ok: true; config: Config } | { ok: false; error: string };

// try/catch around the one call that throws, then guard clauses in order.
export function parseConfig(json: string): Result {
  let data: unknown;
  try {
    data = JSON.parse(json);
  } catch {
    return { ok: false, error: "invalid JSON" };
  }
  if (typeof data !== "object" || data === null || Array.isArray(data)) {
    return { ok: false, error: "not an object" };
  }
  const { host = "localhost", port, debug = false } = data as Record<string, unknown>;
  if (typeof host !== "string" || host === "") return { ok: false, error: "bad host" };
  if (typeof port !== "number" || !Number.isInteger(port) || port < 1 || port > 65535) {
    return { ok: false, error: "bad port" };
  }
  if (typeof debug !== "boolean") return { ok: false, error: "bad debug" };
  return { ok: true, config: { host, port, debug } };
}
