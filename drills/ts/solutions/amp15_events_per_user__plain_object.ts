export function countByUser(events, eventType) {
  const counts = events
    .filter((event) => eventType === undefined || event.event_type === eventType)
    .reduce((tally, event) => {
      tally[event.user_id] = (tally[event.user_id] ?? 0) + 1;
      return tally;
    }, Object.create(null));
  // Object.entries gives [key, value] pairs, the shape the answer wants.
  return Object.entries(counts).sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
}
