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

// LeetCode's level-order form: an array of values with null for a missing
// child, trailing nulls trimmed.
const build = (values: (number | null)[]): any => {
  if (values.length === 0 || values[0] === null) return null;
  const root = new solution.TreeNode(values[0]!);
  const queue: any[] = [root];
  let head = 0;
  let i = 1;
  while (head < queue.length && i < values.length) {
    const node = queue[head++];
    if (i < values.length) {
      const value = values[i++];
      if (value !== null) {
        node.left = new solution.TreeNode(value);
        queue.push(node.left);
      }
    }
    if (i < values.length) {
      const value = values[i++];
      if (value !== null) {
        node.right = new solution.TreeNode(value);
        queue.push(node.right);
      }
    }
  }
  return root;
};

const bst = () => build([6, 2, 8, 0, 4, 7, 9, null, null, 3, 5]);

export function run(): [string, string, string][] {
  if (typeof solution.lowestCommonAncestor !== "function" || typeof solution.TreeNode !== "function") throw new Error("__signature_mismatch__");
  const lca = (p: number, q: number) => attempt(() => solution.lowestCommonAncestor(bst(), p, q));
  return [
    ["lowestCommonAncestor(bst, 2, 8) -- split at the root", show(6), lca(2, 8)],
    ["lowestCommonAncestor(bst, 2, 4) -- an ancestor counts", show(2), lca(2, 4)],
    ["lowestCommonAncestor(bst, 3, 5)", show(4), lca(3, 5)],
    ["lowestCommonAncestor(bst, 7, 9)", show(8), lca(7, 9)],
    ["lowestCommonAncestor(bst, 0, 5)", show(2), lca(0, 5)],
    ["lowestCommonAncestor([1], 1, 1)", show(1), attempt(() => solution.lowestCommonAncestor(build([1]), 1, 1))],
  ];
}
