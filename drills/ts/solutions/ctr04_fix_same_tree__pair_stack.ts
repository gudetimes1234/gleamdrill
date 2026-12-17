export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function isSameTree(p, q) {
  const pairs = [[p, q]];
  while (pairs.length > 0) {
    const [a, b] = pairs.pop();
    if (a === null && b === null) continue;
    if (a === null || b === null || a.val !== b.val) return false;
    pairs.push([a.left, b.left], [a.right, b.right]);
  }
  return true;
}
