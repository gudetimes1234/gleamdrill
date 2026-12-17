// Fix. countLeaves(value) counts the plain values inside a JSON-like value:
// every string, number, boolean and null, however deep it sits in objects
// and arrays. An empty object or array holds none. typeOf is the one from
// the step before. Some counts come out wrong. Run it, read what fails, then
// fix it.
function typeOf(value) {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  return typeof value;
}

export function countLeaves(value) {
  if (typeOf(value) === "object") {
    let total = 0;
    for (const child of Object.values(value)) total += countLeaves(child);
    return total;
  }
  return 1;
}
