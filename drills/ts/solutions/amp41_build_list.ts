export function buildList(vals) {
  return vals.reduceRight((next, val) => ({ val, next }), null);
}
