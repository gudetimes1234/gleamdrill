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

const levels = (node: any): (number | null)[] => {
  const out: (number | null)[] = [];
  const queue: any[] = [node];
  let head = 0;
  while (head < queue.length && out.length < 500) {
    const current = queue[head++];
    if (current === null || current === undefined) {
      out.push(null);
    } else {
      out.push(current.val);
      queue.push(current.left ?? null);
      queue.push(current.right ?? null);
    }
  }
  while (out.length > 0 && out[out.length - 1] === null) out.pop();
  return out;
};

export function run(): [string, string, string][] {
  if (typeof solution.invertTree !== "function" || typeof solution.TreeNode !== "function") throw new Error("__signature_mismatch__");
  const invert = (values: (number | null)[]) => attempt(() => levels(solution.invertTree(build(values))));
  return [
    ["invertTree([4,2,7,1,3,6,9])", show([4, 7, 2, 9, 6, 3, 1]), invert([4, 2, 7, 1, 3, 6, 9])],
    ["invertTree([2,1,3])", show([2, 3, 1]), invert([2, 1, 3])],
    ["invertTree([1,2]) -- one child moves to the other side", show([1, null, 2]), invert([1, 2])],
    ["invertTree([]) -- an empty tree", show([]), invert([])],
    ["invertTree([1]) -- a single node", show([1]), invert([1])],
    [
      "invertTree twice is the original",
      show([4, 2, 7, 1, 3, 6, 9]),
      attempt(() => levels(solution.invertTree(solution.invertTree(build([4, 2, 7, 1, 3, 6, 9]))))),
    ],
  ];
}
