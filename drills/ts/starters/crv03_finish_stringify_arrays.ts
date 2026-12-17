// Finish. stringify(value) writes a value the way JSON.stringify does, for
// numbers, booleans, null, simple strings (no quotes, backslashes or control
// characters in them) and arrays nested to any depth. Objects come later.
// Inside an array, undefined and functions are written as null. Everything
// but arrays is written already. Fill in the TODO.
export function stringify(value) {
  if (value === null) return "null";
  if (Array.isArray(value)) {
    // TODO: write each item the same way, with undefined or a function as null, and join them inside [ ].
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
