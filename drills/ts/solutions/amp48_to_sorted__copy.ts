export function byTime(events) {
  return [...events].sort((a, b) => a.time - b.time);
}
