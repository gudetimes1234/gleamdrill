export function dedupe(events) {
  const seen = new Set();
  const kept = [];
  for (const event of events) {
    const id = event.insert_id;
    // No insert_id: nothing to compare it against, so it always stays.
    if (id !== undefined) {
      if (seen.has(id)) continue;
      seen.add(id);
    }
    kept.push(event);
  }
  return kept;
}
