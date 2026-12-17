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

export function run(): [string, string, string][] {
  if (typeof solution.isSameTree !== "function" || typeof solution.TreeNode !== "function") throw new Error("__signature_mismatch__");
  const same = (a: (number | null)[], b: (number | null)[]) => attempt(() => solution.isSameTree(build(a), build(b)));
  return [
    ["isSameTree([1,2,3], [1,2,3])", show(true), same([1, 2, 3], [1, 2, 3])],
    ["isSameTree([], [])", show(true), same([], [])],
    ["isSameTree([], [1]) -- one tree is empty", show(false), same([], [1])],
    ["isSameTree([1,2], [1,null,2]) -- same values, mirrored", show(false), same([1, 2], [1, null, 2])],
    ["isSameTree([1,2,1], [1,1,2]) -- children swapped", show(false), same([1, 2, 1], [1, 1, 2])],
    ["isSameTree([1,2,3], [1,2]) -- one tree is missing a node", show(false), same([1, 2, 3], [1, 2])],
  ];
}
