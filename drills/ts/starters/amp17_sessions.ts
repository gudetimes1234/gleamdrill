// Group each user's events into sessions by time. Events may arrive out of
// order. A new session starts when the gap since that user's previous event is
// more than gapMs; a gap of exactly gapMs stays in the same session. Return
// [{ userId, start, end, count }] sorted by userId, then start. Do not change
// the input.
export function sessions(events, gapMs) {
  // todo
  return [];
}
