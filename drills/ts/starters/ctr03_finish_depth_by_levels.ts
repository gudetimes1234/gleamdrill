// Finish. maxDepth(root) returns the number of levels in a binary tree, and 0
// for an empty tree. This version uses no recursion: it holds one whole level
// at a time, counts it, and builds the next level from it. Fill in the TODO.
export class TreeNode {
  constructor(val = 0, left = null, right = null) {
    this.val = val;
    this.left = left;
    this.right = right;
  }
}

export function maxDepth(root) {
  let depth = 0;
  let level = root === null ? [] : [root];
  while (level.length > 0) {
    depth++;
    const next = [];
    for (const node of level) {
      // TODO: the next level is made of this node's children. Skip the empty ones.
    }
    level = next;
  }
  return depth;
}
