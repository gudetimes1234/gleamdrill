export function countUsers(events) {
  const counts = new Map();
  for (const event of events) counts.set(event.user_id, (counts.get(event.user_id) ?? 0) + 1);
  return counts;
}
