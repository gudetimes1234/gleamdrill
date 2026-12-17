export function sessions(events, gapMs) {
  // One sort on a copy puts each user's events together, in time order.
  const sorted = [...events].sort((a, b) =>
    a.user_id !== b.user_id ? (a.user_id < b.user_id ? -1 : 1) : a.time - b.time,
  );
  const result = [];
  let current = null;
  for (const event of sorted) {
    if (current && current.userId === event.user_id && event.time - current.end <= gapMs) {
      current.end = event.time;
      current.count++;
    } else {
      // A new user, or too long a gap: open a session. It is already in
      // result, so later events extend it in place.
      current = { userId: event.user_id, start: event.time, end: event.time, count: 1 };
      result.push(current);
    }
  }
  return result;
}
