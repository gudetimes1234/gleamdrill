export function dedupe(events) {
  // Keep an event when it is the first one carrying its insert_id. findIndex
  // scans from the start every time, which is what makes this O(n²).
  return events.filter(
    (event, i) =>
      event.insert_id === undefined ||
      events.findIndex((other) => other.insert_id === event.insert_id) === i,
  );
}
