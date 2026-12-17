export function buildList(vals) {
  let head = null;
  for (let i = vals.length - 1; i >= 0; i--) head = { val: vals[i], next: head };
  return head;
}
