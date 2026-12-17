export function swapKthWithHead(head, k) {
  // O(n) memory: hold every node, swap two slots, then relink the lot.
  const nodes = [];
  for (let node = head; node !== null; node = node.next) nodes.push(node);
  const t = nodes.length - k;
  [nodes[0], nodes[t]] = [nodes[t], nodes[0]];
  for (let i = 0; i < nodes.length; i++) nodes[i].next = nodes[i + 1] ?? null;
  return nodes[0];
}
