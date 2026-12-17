// Finish. mergeTwoLists(list1, list2) splices two sorted lists into one sorted
// list, reusing their nodes, and returns its head. The dummy node gives the
// first real node something to hang from. Two lines are missing: fill in the
// TODOs.
export class ListNode {
  constructor(val = 0, next = null) {
    this.val = val;
    this.next = next;
  }
}

export function mergeTwoLists(list1, list2) {
  const dummy = new ListNode();
  let tail = dummy;
  while (list1 !== null && list2 !== null) {
    if (list1.val <= list2.val) {
      tail.next = list1;
      list1 = list1.next;
    } else {
      tail.next = list2;
      list2 = list2.next;
    }
    // TODO: tail must stay on the last node of the merged list.
  }
  // TODO: one list can still have nodes left, already sorted. Attach them.
  return dummy.next;
}
