export function splitAtColon(text) {
  const [head, ...rest] = text.split(":");
  return [head, rest.join(":")];
}
