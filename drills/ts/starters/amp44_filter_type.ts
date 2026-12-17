// Works. Rewrite it with filter.
export function ofType(events, type) {
  const kept = [];
  for (const event of events) {
    if (event.event_type === type) kept.push(event);
  }
  return kept;
}
