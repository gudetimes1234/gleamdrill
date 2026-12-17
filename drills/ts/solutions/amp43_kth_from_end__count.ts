export function kthFromEnd(head, k) {
  let n = 0;
  for (let node = head; node !== null; node = node.next) n++;
  let node = head;
  for (let i = 0; i < n - k; i++) node = node.next;
  return node;
}
