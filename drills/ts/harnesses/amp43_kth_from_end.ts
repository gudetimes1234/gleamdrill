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

type ListNode = { val: number; next: ListNode | null };
const nodes = (vals: number[]): ListNode[] => {
  const made: ListNode[] = vals.map((val) => ({ val, next: null }));
  made.forEach((node, i) => (node.next = made[i + 1] ?? null));
  return made;
};

export function run(): [string, string, string][] {
  if (typeof solution.kthFromEnd !== "function") throw new Error("__signature_mismatch__");
  const { kthFromEnd } = solution;
  return [
    ["k = 1 is the last node", show(6), attempt(() => kthFromEnd(nodes([1, 2, 3, 4, 5, 6])[0], 1).val)],
    ["k = 2 is the one before it", show(5), attempt(() => kthFromEnd(nodes([1, 2, 3, 4, 5, 6])[0], 2).val)],
    ["k = n is the head", show(1), attempt(() => kthFromEnd(nodes([1, 2, 3, 4, 5, 6])[0], 6).val)],
    ["a one-node list with k = 1", show(9), attempt(() => kthFromEnd(nodes([9])[0], 1).val)],
    [
      "it returns the node itself, not a copy",
      show(true),
      attempt(() => {
        const list = nodes([1, 2, 3, 4]);
        return kthFromEnd(list[0], 3) === list[1];
      }),
    ],
  ];
}
