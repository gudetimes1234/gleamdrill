export function ofType(events, type) {
  return events.filter((event) => event.event_type === type);
}
