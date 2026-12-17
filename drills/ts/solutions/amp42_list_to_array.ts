export function toArray(head) {
  const vals = [];
  let node = head;
  while (node !== null) {
    vals.push(node.val);
    node = node.next;
  }
  return vals;
}
