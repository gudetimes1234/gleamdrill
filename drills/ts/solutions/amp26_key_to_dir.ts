const KEYS = { ArrowUp: "up", w: "up", ArrowDown: "down", s: "down", ArrowLeft: "left", a: "left", ArrowRight: "right", d: "right" };

export function keyToDir(key) {
  return KEYS[key] ?? null;
}
