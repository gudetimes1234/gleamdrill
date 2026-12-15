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
  if (typeof solution.describe !== "function") throw new Error("__signature_mismatch__");
  const { describe } = solution;
  return [
    ["just a name", show("Ana (member)"), attempt(() => describe({ name: "Ana" }))],
    ["a role", show("Ana (admin)"), attempt(() => describe({ name: "Ana", role: "admin" }))],
    ["tags", show("Ana (member) #new #beta"), attempt(() => describe({ name: "Ana", tags: ["new", "beta"] }))],
    ["no tags in the list", show("Ana (member)"), attempt(() => describe({ name: "Ana", tags: [] }))],
    ["the name is trimmed", show("Ben (member)"), attempt(() => describe({ name: "  Ben  " }))],
    ["a blank name is anonymous", show("anonymous (member)"), attempt(() => describe({ name: "   " }))],
    ["an empty role stays empty", show("Ana ()"), attempt(() => describe({ name: "Ana", role: "" }))],
    [
      "everything at once",
      show("Cat (owner) #vip"),
      attempt(() => describe({ name: " Cat", role: "owner", tags: ["vip"] })),
    ],
  ];
}
