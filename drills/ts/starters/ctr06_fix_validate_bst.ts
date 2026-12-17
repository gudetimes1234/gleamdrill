// Fix. isValidBST(root) is true when the tree is a binary search tree: every
// value in a node's left subtree is smaller than the node, and every value in
// its right subtree is bigger (no equal values). within() carries the range
// that ancestors allow. It accepts some trees that are not search trees. Run
// it, read what fails, then fix it.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function isValidBST(root) {
  return within(root, null, null);
}

// Every value in this subtree must be above low and below high.
function within(node, low, high) {
  if (node === null) return true;
  if (low !== null && node.val <= low) return false;
  if (high !== null && node.val >= high) return false;
  return within(node.left, low, node.val) && within(node.right, low, high);
}
