export function nextFood(food) {
  const [, ...rest] = food;
  return rest;
}
