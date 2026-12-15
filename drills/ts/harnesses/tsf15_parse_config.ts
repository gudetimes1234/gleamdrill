import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

export function run(): [string, string, string][] {
  if (typeof solution.parseConfig !== "function") throw new Error("__signature_mismatch__");
  const { parseConfig } = solution;
  const good = (host: string, port: number, debug: boolean) => ({ ok: true, config: { host, port, debug } });
  const bad = (error: string) => ({ ok: false, error });
  const cases: [string, unknown][] = [
    ['{"host":"db","port":5432,"debug":true}', good("db", 5432, true)],
    ['{"port":80}', good("localhost", 80, false)],
    ['{"port":8080,"extra":1}', good("localhost", 8080, false)],
    ["{", bad("invalid JSON")],
    ["", bad("invalid JSON")],
    ["[]", bad("not an object")],
    ["null", bad("not an object")],
    ["42", bad("not an object")],
    ['{"host":"","port":80}', bad("bad host")],
    ['{"host":5,"port":80}', bad("bad host")],
    ["{}", bad("bad port")],
    ['{"port":"80"}', bad("bad port")],
    ['{"port":0}', bad("bad port")],
    ['{"port":65536}', bad("bad port")],
    ['{"port":80.5}', bad("bad port")],
    ['{"port":80,"debug":"yes"}', bad("bad debug")],
    ['{"host":"","port":0}', bad("bad host")],
  ];
  return cases.map(([json, want]): [string, string, string] => [
    `parseConfig(${json === "" ? "an empty string" : json})`,
    show(want),
    attempt(() => parseConfig(json)),
  ]);
}
