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
  if (typeof solution.reverseList !== "function" || typeof solution.ListNode !== "function") throw new Error("__signature_mismatch__");
  const reverse = (values: number[]) => attempt(() => listValues(solution.reverseList(chain(values))));
  return [
    ["reverseList([1,2,3,4,5])", show([5, 4, 3, 2, 1]), reverse([1, 2, 3, 4, 5])],
    ["reverseList([1,2])", show([2, 1]), reverse([1, 2])],
    ["reverseList([]) -- an empty list", show([]), reverse([])],
    ["reverseList([7])", show([7]), reverse([7])],
    ["reverseList([3,3,1]) -- repeated values", show([1, 3, 3]), reverse([3, 3, 1])],
    [
      "the old head becomes the tail and points at null",
      show(null),
      attempt(() => {
        const head = chain([1, 2, 3]);
        solution.reverseList(head);
        return head.next;
      }),
    ],
  ];
}
