// Works. Rewrite it with map(Number).
export function toNumbers(parts) {
  const nums = [];
  for (const part of parts) nums.push(parseInt(part, 10));
  return nums;
}
