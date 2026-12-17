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
  if (typeof solution.isValidBST !== "function" || typeof solution.TreeNode !== "function") throw new Error("__signature_mismatch__");
  const valid = (values: (number | null)[]) => attempt(() => solution.isValidBST(build(values)));
  return [
    ["isValidBST([2,1,3])", show(true), valid([2, 1, 3])],
    ["isValidBST([]) -- an empty tree", show(true), valid([])],
    ["isValidBST([1])", show(true), valid([1])],
    ["isValidBST([5,1,4,null,null,3,6]) -- 4 is right of 5", show(false), valid([5, 1, 4, null, null, 3, 6])],
    ["isValidBST([5,4,6,null,null,3,7]) -- 3 is below 6 but right of 5", show(false), valid([5, 4, 6, null, null, 3, 7])],
    ["isValidBST([2,2]) -- equal values are not allowed", show(false), valid([2, 2])],
    ["isValidBST([8,4,12,2,6,10,14])", show(true), valid([8, 4, 12, 2, 6, 10, 14])],
  ];
}
