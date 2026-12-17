// Fix. maxDepth(root) returns the number of nodes on the longest path from
// the root down to a leaf, and 0 for an empty tree. It works on full trees
// and crashes on others. Run it, read what fails, then fix it.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function maxDepth(root) {
  if (root.left === null && root.right === null) return 1;
  return 1 + Math.max(maxDepth(root.left), maxDepth(root.right));
}
