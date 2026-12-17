export function byUser(events) {
  return Map.groupBy(events, (event) => event.user_id);
}
