// Fix. removeNthFromEnd(head, n) removes the nth node from the end (n = 1 is
// the tail) and returns the head, or returns the list unchanged when it has
// fewer than n nodes. Two pointers walk with a fixed gap so that, when
// ahead reaches the tail, behind is on the node before the one to remove.
// It removes the wrong node. Run it, read what fails, then fix it.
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
  for (let i = 0; i < n - 1; i++) {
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
