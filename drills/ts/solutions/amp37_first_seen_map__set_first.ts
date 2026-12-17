export function indexWords(words) {
  return new Map([...new Set(words)].map((word, i) => [word, i]));
}
