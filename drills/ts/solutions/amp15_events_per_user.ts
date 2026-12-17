export function countByUser(events, eventType) {
  const counts = new Map();
  for (const event of events) {
    if (eventType !== undefined && event.event_type !== eventType) continue;
    counts.set(event.user_id, (counts.get(event.user_id) ?? 0) + 1);
  }
  // Most events first; a tie goes to the smaller user id. Two entries never
  // share a user id, so the id comparison never has to return 0.
  return [...counts].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
}
