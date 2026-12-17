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
  if (typeof solution.levelOrder !== "function" || typeof solution.TreeNode !== "function") throw new Error("__signature_mismatch__");
  const order = (values: (number | null)[]) => attempt(() => solution.levelOrder(build(values)));
  return [
    ["levelOrder([3,9,20,null,null,15,7])", show([[3], [9, 20], [15, 7]]), order([3, 9, 20, null, null, 15, 7])],
    ["levelOrder([]) -- an empty tree", show([]), order([])],
    ["levelOrder([1])", show([[1]]), order([1])],
    ["levelOrder([1,2,3,4,5,6,7])", show([[1], [2, 3], [4, 5, 6, 7]]), order([1, 2, 3, 4, 5, 6, 7])],
    ["levelOrder([1,null,3,null,4]) -- missing left children", show([[1], [3], [4]]), order([1, null, 3, null, 4])],
  ];
}
