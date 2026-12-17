import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

type E = solution.ValidationError;
// Errors may come back in any order; compare them sorted by path, then reason.
const sorted = (errors: E[]) =>
  [...errors].sort((a, b) => (a.path + " " + a.reason < b.path + " " + b.reason ? -1 : 1));
const errs = (...pairs: [string, solution.Reason][]) => sorted(pairs.map(([path, reason]) => ({ path, reason })));

const user: solution.Schema = {
  type: "object",
  properties: {
    name: { type: "string" },
    age: { type: "number" },
    admin: { type: "boolean", optional: true },
    tags: { type: "array", items: { type: "string" } },
    address: {
      type: "object",
      properties: { city: { type: "string" }, zip: { type: "string" } },
    },
  },
};
const good = () => ({ name: "Ada", age: 36, tags: ["x"], address: { city: "London", zip: "N1" } });

export function run(): [string, string, string][] {
  if (typeof solution.validate !== "function") throw new Error("__signature_mismatch__");
  const check = (value: unknown, schema: solution.Schema) => () => sorted(solution.validate(value, schema));
  return [
    ["a valid object has no errors", show([]), attempt(check(good(), user))],
    ["an optional field may be present", show([]), attempt(check({ ...good(), admin: true }, user))],
    [
      "a missing field",
      show(errs(["$.age", "missing"])),
      attempt(check({ name: "Ada", tags: [], address: { city: "L", zip: "Z" } }, user)),
    ],
    ["a field of the wrong type", show(errs(["$.age", "wrong type"])), attempt(check({ ...good(), age: "36" }, user))],
    ["an unexpected field", show(errs(["$.email", "unexpected field"])), attempt(check({ ...good(), email: "a@b" }, user))],
    [
      "a nested object reports its full path",
      show(errs(["$.address.zip", "missing"])),
      attempt(check({ ...good(), address: { city: "London" } }, user)),
    ],
    ["a bad array element names its index", show(errs(["$.tags[1]", "wrong type"])), attempt(check({ ...good(), tags: ["a", 2, "c"] }, user))],
    ["an empty array is valid", show([]), attempt(check({ ...good(), tags: [] }, user))],
    [
      "objects inside an array",
      show(errs(["$[1].id", "wrong type"], ["$[2].id", "missing"])),
      attempt(check([{ id: 1 }, { id: "2" }, {}], { type: "array", items: { type: "object", properties: { id: { type: "number" } } } })),
    ],
    ["null is not an object", show(errs(["$.address", "wrong type"])), attempt(check({ ...good(), address: null }, user))],
    ["an array is not an object", show(errs(["$.address", "wrong type"])), attempt(check({ ...good(), address: [] }, user))],
    ["a wrong root type is one error at $", show(errs(["$", "wrong type"])), attempt(check("Ada", user))],
    ["a wrong type does not look inside", show(errs(["$.tags", "wrong type"])), attempt(check({ ...good(), tags: "a,b" }, user))],
    [
      "every error is reported, not just the first",
      show(errs(["$.address.city", "wrong type"], ["$.age", "missing"], ["$.extra", "unexpected field"], ["$.name", "wrong type"])),
      attempt(check({ name: 1, tags: [], address: { city: 2, zip: "Z" }, extra: true }, user)),
    ],
    ["a scalar schema", show(errs(["$", "wrong type"])), attempt(check(true, { type: "number" }))],
    [
      "a field named like an Object method is still unexpected",
      show(errs(["$.constructor", "unexpected field"], ["$.toString", "unexpected field"])),
      attempt(check({ ...good(), constructor: 1, toString: "x" }, user)),
    ],
  ];
}
