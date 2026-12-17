export function gaps(times) {
  return times.slice(1).map((time, i) => time - times[i]);
}
