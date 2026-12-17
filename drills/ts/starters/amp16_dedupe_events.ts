// SDKs retry failed sends, so the same event can arrive twice with the same
// insert_id. Keep the first event for each insert_id, in arrival order. An
// event with no insert_id is always kept. Return a new array and do not change
// the input.
export function dedupe(events) {
  // todo
  return [];
}
