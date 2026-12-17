export function gaps(times) {
  const result = [];
  for (let i = 1; i < times.length; i++) result.push(times[i] - times[i - 1]);
  return result;
}
