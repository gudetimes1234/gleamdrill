export function toPairs(counts) {
  const pairs = [];
  for (const [key, value] of counts) pairs.push([key, value]);
  return pairs;
}
