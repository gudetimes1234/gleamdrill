// Works, but changes events. Rewrite it with toSorted.
export function byTime(events) {
  return events.sort((a, b) => a.time - b.time);
}
