export function kthFromEnd(head, k) {
  let ahead = head;
  for (let i = 0; i < k; i++) ahead = ahead.next;
  let behind = head;
  while (ahead !== null) {
    ahead = ahead.next;
    behind = behind.next;
  }
  return behind;
}
