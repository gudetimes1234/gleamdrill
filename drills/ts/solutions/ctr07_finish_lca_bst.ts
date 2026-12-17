export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function lowestCommonAncestor(root, p, q) {
  if (p < root.val && q < root.val) return lowestCommonAncestor(root.left, p, q);
  if (p > root.val && q > root.val) return lowestCommonAncestor(root.right, p, q);
  return root.val;
}
