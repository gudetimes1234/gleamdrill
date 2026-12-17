export function typeOf(value) {
  // "[object Null]", "[object Array]", "[object Object]", "[object String]", ...
  return Object.prototype.toString.call(value).slice(8, -1).toLowerCase();
}
