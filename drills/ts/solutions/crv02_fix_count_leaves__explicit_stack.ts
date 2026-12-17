export function countLeaves(value) {
  let count = 0;
  const stack = [value];
  while (stack.length > 0) {
    const item = stack.pop();
    // Objects and arrays both hold values; null is a value itself.
    if (item !== null && typeof item === "object") stack.push(...Object.values(item));
    else count++;
  }
  return count;
}
