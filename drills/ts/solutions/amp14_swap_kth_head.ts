export function swapKthWithHead(head, k) {
  // Put ahead k nodes past the head. Null means k == n: the target is the head.
  let ahead = head;
  for (let i = 0; i < k; i++) ahead = ahead.next;
  if (ahead === null) return head;

  // Move both until ahead is the tail. The gap stays k, so before ends one
  // node short of the k-th from the end: the node whose next is the target.
  let before = head;
  while (ahead.next !== null) {
    ahead = ahead.next;
    before = before.next;
  }
  const target = before.next;

  // Adjacent: the target is the second node, and its before is the head.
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
