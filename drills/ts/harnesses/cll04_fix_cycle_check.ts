import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run: in a fix-and-finish drill the crash is the clue.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// pos is the index the tail links back to, or null for a list that ends.
const chain = (values: number[], pos: number | null) => {
  const nodes = values.map((value) => new solution.ListNode(value));
  nodes.forEach((node: any, i: number) => {
    node.next = i + 1 < nodes.length ? nodes[i + 1] : null;
  });
  if (nodes.length > 0 && pos !== null) (nodes[nodes.length - 1] as any).next = nodes[pos];
  return nodes.length > 0 ? nodes[0] : null;
};

export function run(): [string, string, string][] {
  if (typeof solution.hasCycle !== "function" || typeof solution.ListNode !== "function") throw new Error("__signature_mismatch__");
  const check = (values: number[], pos: number | null) => attempt(() => solution.hasCycle(chain(values, pos)));
  return [
    ["hasCycle([3,2,0,-4], tail -> index 1)", show(true), check([3, 2, 0, -4], 1)],
    ["hasCycle([1,2], tail -> index 0)", show(true), check([1, 2], 0)],
    ["hasCycle([1], tail -> index 0) -- a node pointing at itself", show(true), check([1], 0)],
    ["hasCycle([]) -- an empty list", show(false), check([], null)],
    ["hasCycle([1,2], no cycle)", show(false), check([1, 2], null)],
    ["hasCycle([1], no cycle)", show(false), check([1], null)],
    ["hasCycle([1,2,3], no cycle) -- an odd length", show(false), check([1, 2, 3], null)],
    ["hasCycle([1,1,1,1], no cycle) -- repeated values are not a loop", show(false), check([1, 1, 1, 1], null)],
  ];
}
