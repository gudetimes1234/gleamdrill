// Fix. isSameTree(p, q) is true when the two binary trees have the same shape
// and the same value in every node. It says yes too often. Run it, read what
// fails, then fix it.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function isSameTree(p, q) {
  if (p === null || q === null) return true;
  return p.val === q.val && isSameTree(p.left, q.left) && isSameTree(p.right, q.right);
}
