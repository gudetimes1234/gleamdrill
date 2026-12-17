export function hasRepeat(events) {
  const seen = new Set();
  for (const event of events) {
    if (seen.has(event.insert_id)) return true;
    seen.add(event.insert_id);
  }
  return false;
}
