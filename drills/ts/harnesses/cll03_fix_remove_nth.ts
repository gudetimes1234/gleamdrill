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

const chain = (values: number[]) => {
  let head: any = null;
  for (let i = values.length - 1; i >= 0; i--) head = new solution.ListNode(values[i], head);
  return head;
};

// Stops after 1000 nodes, so a list that loops back on itself still prints.
const listValues = (node: any) => {
  const out: number[] = [];
  while (node !== null && node !== undefined && out.length < 1000) {
    out.push(node.val);
    node = node.next;
  }
  return out;
};

export function run(): [string, string, string][] {
  if (typeof solution.removeNthFromEnd !== "function" || typeof solution.ListNode !== "function") throw new Error("__signature_mismatch__");
  const remove = (values: number[], n: number) => attempt(() => listValues(solution.removeNthFromEnd(chain(values), n)));
  return [
    ["removeNthFromEnd([1,2,3,4,5], 2)", show([1, 2, 3, 5]), remove([1, 2, 3, 4, 5], 2)],
    ["removeNthFromEnd([1,2,3,4,5], 1) -- the tail goes", show([1, 2, 3, 4]), remove([1, 2, 3, 4, 5], 1)],
    ["removeNthFromEnd([1], 1)", show([]), remove([1], 1)],
    ["removeNthFromEnd([1,2], 1)", show([1]), remove([1, 2], 1)],
    ["removeNthFromEnd([1,2], 2) -- the head goes", show([2]), remove([1, 2], 2)],
    ["removeNthFromEnd([1,2,3], 3) -- the head of a longer list", show([2, 3]), remove([1, 2, 3], 3)],
    ["removeNthFromEnd([1,2,3], 5) -- nothing to remove", show([1, 2, 3]), remove([1, 2, 3], 5)],
  ];
}
