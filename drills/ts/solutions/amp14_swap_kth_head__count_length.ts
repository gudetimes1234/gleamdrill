export function swapKthWithHead(head, k) {
  // First pass: count the nodes.
  let n = 0;
  for (let node = head; node !== null; node = node.next) n++;
  if (k === n) return head;

  // Second pass: the target is node n - k (0-based), so stop one before it.
  let before = head;
  for (let i = 1; i < n - k; i++) before = before.next;
  const target = before.next;

  if (before === head) {
    head.next = target.next;
    target.next = head;
    return target;
  }
  const afterHead = head.next;
  before.next = head;
  head.next = target.next;
  target.next = afterHead;
  return target;
}
