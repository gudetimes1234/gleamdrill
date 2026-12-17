export function indexWords(words) {
  const index = new Map();
  for (const word of words) if (!index.has(word)) index.set(word, index.size);
  return index;
}
