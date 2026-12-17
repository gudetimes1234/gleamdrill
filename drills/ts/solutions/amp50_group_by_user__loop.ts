export function byUser(events) {
  const groups = new Map();
  for (const event of events) {
    const group = groups.get(event.user_id);
    if (group) group.push(event);
    else groups.set(event.user_id, [event]);
  }
  return groups;
}
