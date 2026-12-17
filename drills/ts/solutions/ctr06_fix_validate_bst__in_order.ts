export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function isValidBST(root) {
  const values = [];
  inOrder(root, values);
  return values.every((value, i) => i === 0 || values[i - 1] < value);
}

function inOrder(node, values) {
  if (node === null) return;
  inOrder(node.left, values);
  values.push(node.val);
  inOrder(node.right, values);
}
