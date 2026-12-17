const OPPOSITE = { up: "down", down: "up", left: "right", right: "left" };

export function isReverse(current, next) {
  return OPPOSITE[current] === next;
}
