export function byTime(events) {
  return events.toSorted((a, b) => a.time - b.time);
}
