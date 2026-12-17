export function stringify(value) {
  if (value === null) return "null";
  if (Array.isArray(value)) {
    let out = "[";
    for (let i = 0; i < value.length; i++) {
      if (i > 0) out += ",";
      const item = stringify(value[i]);
      out += item === undefined ? "null" : item;
    }
    return out + "]";
  }
  if (typeof value === "number") return Number.isFinite(value) ? String(value) : "null";
  if (typeof value === "boolean") return String(value);
  if (typeof value === "string") return '"' + value + '"';
  return undefined;
}
