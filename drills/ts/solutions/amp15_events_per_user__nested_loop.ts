export function countByUser(events, eventType) {
  const wanted = events.filter((event) => eventType === undefined || event.event_type === eventType);
  const users = [];
  for (const event of wanted) {
    if (!users.includes(event.user_id)) users.push(event.user_id);
  }
  // For every user, scan the whole list again and count their events.
  const rows = [];
  for (const userId of users) {
    let count = 0;
    for (const event of wanted) {
      if (event.user_id === userId) count++;
    }
    rows.push([userId, count]);
  }
  return rows.sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
}
