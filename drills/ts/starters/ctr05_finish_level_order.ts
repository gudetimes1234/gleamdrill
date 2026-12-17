// Finish. levelOrder(root) returns the values of a binary tree level by
// level, left to right: [[3], [9, 20], [15, 7]]. The queue holds the nodes
// still to visit; size, taken before the inner loop, says how many of them
// belong to the current level. Fill in the TODO.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function levelOrder(root) {
  const levels = [];
  const queue = root === null ? [] : [root];
  while (queue.length > 0) {
    const size = queue.length;
    const level = [];
    for (let i = 0; i < size; i++) {
      const node = queue.shift();
      level.push(node.val);
      // TODO: queue this node's children for the next level, left first.
    }
    levels.push(level);
  }
  return levels;
}
