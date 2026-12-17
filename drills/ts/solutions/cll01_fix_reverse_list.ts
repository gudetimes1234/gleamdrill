export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function reverseList(head) {
  let previous = null;
  while (head !== null) {
    const following = head.next;
    head.next = previous;
    previous = head;
    head = following;
  }
  return previous;
}
