export function hasRepeat(events) {
  const seen = [];
  for (const event of events) {
    if (seen.includes(event.insert_id)) return true;
    seen.push(event.insert_id);
  }
  return false;
}
