function typeOf(value) {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  return typeof value;
}

export function countLeaves(value) {
  const kind = typeOf(value);
  if (kind === "object" || kind === "array") {
    let total = 0;
    for (const child of Object.values(value)) total += countLeaves(child);
    return total;
  }
  return 1;
}
