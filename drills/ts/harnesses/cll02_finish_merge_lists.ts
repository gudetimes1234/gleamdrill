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
  if (typeof solution.mergeTwoLists !== "function" || typeof solution.ListNode !== "function") throw new Error("__signature_mismatch__");
  const merge = (a: number[], b: number[]) => attempt(() => listValues(solution.mergeTwoLists(chain(a), chain(b))));
  return [
    ["mergeTwoLists([1,2,4], [1,3,4])", show([1, 1, 2, 3, 4, 4]), merge([1, 2, 4], [1, 3, 4])],
    ["mergeTwoLists([], [])", show([]), merge([], [])],
    ["mergeTwoLists([], [0])", show([0]), merge([], [0])],
    ["mergeTwoLists([5], [1,2,3]) -- the leftover is the first list", show([1, 2, 3, 5]), merge([5], [1, 2, 3])],
    ["mergeTwoLists([1,2,3], [7,8]) -- the leftover is the second list", show([1, 2, 3, 7, 8]), merge([1, 2, 3], [7, 8])],
    ["mergeTwoLists([2], [1])", show([1, 2]), merge([2], [1])],
  ];
}
