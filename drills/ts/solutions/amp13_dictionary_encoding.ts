export function encode(input) {
  if (input === "") return "";
  const dictionary = [];
  const index = new Map(); // word -> its position in dictionary
  const indices = [];
  for (const word of input.split(",")) {
    if (!index.has(word)) {
      index.set(word, dictionary.length);
      dictionary.push(word);
    }
    indices.push(index.get(word));
  }
  return dictionary.join(",") + ":" + indices.join(",");
}

export function decode(compressed) {
  if (compressed === "") return "";
  // Words never hold a colon, so the first one is the only one.
  const [dictionaryPart, indexPart] = compressed.split(":");
  const dictionary = dictionaryPart.split(",");
  return indexPart
    .split(",")
    .map((index) => dictionary[Number(index)])
    .join(",");
}
