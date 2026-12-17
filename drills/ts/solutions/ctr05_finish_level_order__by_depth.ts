export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function levelOrder(root) {
  const levels = [];
  collect(root, 0, levels);
  return levels;
}

function collect(node, depth, levels) {
  if (node === null) return;
  if (levels.length === depth) levels.push([]);
  levels[depth].push(node.val);
  collect(node.left, depth + 1, levels);
  collect(node.right, depth + 1, levels);
}
