export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function removeNthFromEnd(head, n) {
  let length = 0;
  for (let node = head; node !== null; node = node.next) length++;
  const index = length - n;
  if (index < 0) return head;
  const dummy = new ListNode(0, head);
  let before = dummy;
  for (let i = 0; i < index; i++) before = before.next;
  before.next = before.next.next;
  return dummy.next;
}
