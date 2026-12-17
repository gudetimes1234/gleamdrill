export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function removeNthFromEnd(head, n) {
  const dummy = new ListNode(0, head);
  let behind = dummy;
  let ahead = dummy;
  for (let i = 0; i < n; i++) {
    if (ahead.next === null) return head;
    ahead = ahead.next;
  }
  while (ahead.next !== null) {
    behind = behind.next;
    ahead = ahead.next;
  }
  behind.next = behind.next.next;
  return dummy.next;
}
