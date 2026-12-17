// Finish. lowestCommonAncestor(root, p, q) returns the value of the deepest
// node that has both p and q in its subtree, in a binary search tree that
// holds both values. A node counts as being in its own subtree. Use the
// ordering: no need to find p or q first. Fill in the two TODOs.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function lowestCommonAncestor(root, p, q) {
  if (p < root.val && q < root.val) {
    // TODO: both values are smaller than root.val. Where is their split point?
  }
  if (p > root.val && q > root.val) {
    // TODO: both values are bigger than root.val.
  }
  return root.val;
}
