export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function reverseList(head) {
  if (head === null || head.next === null) return head;
  const reversedRest = reverseList(head.next);
  head.next.next = head;
  head.next = null;
  return reversedRest;
}
