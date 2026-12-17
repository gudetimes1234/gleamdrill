export function sessions(events, gapMs) {
  // Each user's times in a fresh array, so sorting them leaves the input alone.
  const byUser = new Map();
  for (const event of events) {
    const times = byUser.get(event.user_id);
    if (times) times.push(event.time);
    else byUser.set(event.user_id, [event.time]);
  }

  const result = [];
  for (const userId of [...byUser.keys()].sort()) {
    const times = byUser.get(userId).sort((a, b) => a - b);
    let current = { userId, start: times[0], end: times[0], count: 1 };
    for (const time of times.slice(1)) {
      // Measure from the previous event (current.end), not from the start.
      if (time - current.end > gapMs) {
        result.push(current);
        current = { userId, start: time, end: time, count: 1 };
      } else {
        current.end = time;
        current.count++;
      }
    }
    result.push(current);
  }
  return result;
}
