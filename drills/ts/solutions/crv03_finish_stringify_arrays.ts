export function stringify(value) {
  if (value === null) return "null";
  if (Array.isArray(value)) {
    return "[" + value.map((item) => stringify(item) ?? "null").join(",") + "]";
  }
  switch (typeof value) {
    case "number":
      return Number.isFinite(value) ? String(value) : "null";
    case "boolean":
      return String(value);
    case "string":
      return '"' + value + '"';
  }
  return undefined;
}
