// Fix. invertTree(root) mirrors a binary tree in place, swapping the left and
// right child of every node, and returns the root. It runs, but the tree it
// gives back has the same subtree on both sides. Run it, read what fails,
// then fix it.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function invertTree(root) {
  if (root === null) return null;
  root.left = invertTree(root.right);
  root.right = invertTree(root.left);
  return root;
}
