// Fix. hasCycle(head) is true when following next pointers from head comes
// back to a node already visited, and false when the list ends at null. slow
// takes one step at a time and fast takes two; if there is a loop, fast laps
// slow and they meet. It finds loops, but some plain lists crash it. Run it,
// read what fails, then fix it.
export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function hasCycle(head) {
  let slow = head;
  let fast = head;
  while (fast !== null) {
    slow = slow.next;
    fast = fast.next.next;
    if (slow === fast) return true;
  }
  return false;
}
