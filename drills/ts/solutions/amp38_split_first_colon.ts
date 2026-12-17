export function splitAtColon(text) {
  const at = text.indexOf(":");
  if (at === -1) return [text, ""];
  return [text.slice(0, at), text.slice(at + 1)];
}
