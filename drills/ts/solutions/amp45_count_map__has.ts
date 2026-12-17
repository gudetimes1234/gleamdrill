export function countUsers(events) {
  const counts = new Map();
  for (const event of events) {
    if (counts.has(event.user_id)) counts.set(event.user_id, counts.get(event.user_id) + 1);
    else counts.set(event.user_id, 1);
  }
  return counts;
}
