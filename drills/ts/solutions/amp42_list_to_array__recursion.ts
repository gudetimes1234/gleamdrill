export function toArray(head) {
  if (head === null) return [];
  return [head.val, ...toArray(head.next)];
}
