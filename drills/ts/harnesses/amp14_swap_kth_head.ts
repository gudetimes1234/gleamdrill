import * as solution from "./solution";

type ListNode = { val: number; next: ListNode | null };

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// Builds the list, swaps, and reads it back as vals. Besides the vals it checks
// that the original nodes were relinked: none made, none changed, and the
// nodes themselves (not just their vals) are in the swapped order.
function swapped(vals: number[], k: number): () => unknown {
  return () => {
    const originals: ListNode[] = vals.map((val) => ({ val, next: null }));
    originals.forEach((node, i) => (node.next = originals[i + 1] ?? null));

    const head = solution.swapKthWithHead(originals[0], k) as ListNode | null;

    const seen: ListNode[] = [];
    for (let node = head; node !== null && node !== undefined; node = node.next) {
      seen.push(node);
      if (seen.length > vals.length) return "the list loops back on itself";
    }
    if (originals.some((node, i) => node.val !== vals[i])) return "values were swapped, not nodes";
    if (seen.some((node) => !originals.includes(node))) return "new nodes were made, not relinked";

    const order = originals.slice();
    const t = vals.length - k;
    [order[0], order[t]] = [order[t], order[0]];
    const result = seen.map((node) => node.val);
    const sameVals = show(result) === show(order.map((node) => node.val));
    if (sameVals && seen.some((node, i) => node !== order[i])) return "right vals, but the nodes did not move";
    return result;
  };
}

const ONE_TO_SIX = [1, 2, 3, 4, 5, 6];

export function run(): [string, string, string][] {
  if (typeof solution.swapKthWithHead !== "function") throw new Error("__signature_mismatch__");
  return [
    ["k = 1 swaps the head with the tail", show([6, 2, 3, 4, 5, 1]), attempt(swapped(ONE_TO_SIX, 1))],
    ["k = 2 swaps the head with the second to last", show([5, 2, 3, 4, 1, 6]), attempt(swapped(ONE_TO_SIX, 2))],
    ["k = 5: the target is right after the head", show([2, 1, 3, 4, 5, 6]), attempt(swapped(ONE_TO_SIX, 5))],
    ["k = n: the target is the head, nothing changes", show(ONE_TO_SIX), attempt(swapped(ONE_TO_SIX, 6))],
    ["the middle of an odd length list", show([3, 2, 1, 4, 5]), attempt(swapped([1, 2, 3, 4, 5], 3))],
    ["a single node", show([7]), attempt(swapped([7], 1))],
    ["two nodes, k = 1", show([2, 1]), attempt(swapped([1, 2], 1))],
    ["two nodes, k = 2", show([1, 2]), attempt(swapped([1, 2], 2))],
    ["three nodes, k = 1", show([3, 2, 1]), attempt(swapped([1, 2, 3], 1))],
    ["three nodes, k = 2: the target is right after the head", show([2, 1, 3]), attempt(swapped([1, 2, 3], 2))],
    ["a longer list", show([8, 2, 3, 4, 5, 6, 7, 1, 9, 10]), attempt(swapped([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 3))],
    ["equal vals still have to move as nodes", show([4, 9, 4, 4]), attempt(swapped([4, 9, 4, 4], 1))],
  ];
}
