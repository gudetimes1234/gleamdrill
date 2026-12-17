export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function reverseList(head, previous = null) {
  if (head === null) return previous;
  const following = head.next;
  head.next = previous;
  return reverseList(following, head);
}
