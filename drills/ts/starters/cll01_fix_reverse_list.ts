// Fix. reverseList(head) should reverse a singly linked list in place and
// return the new head: 1 -> 2 -> 3 becomes 3 -> 2 -> 1. It runs, but it
// returns far too little of the list. Run it, read what fails, then change
// as little as you can.
export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function reverseList(head) {
  let previous = null;
  while (head !== null) {
    head.next = previous;
    previous = head;
    head = head.next;
  }
  return previous;
}
