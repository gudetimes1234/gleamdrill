export function encode(input) {
  if (input === "") return "";
  const dictionary = [];
  const indices = [];
  for (const word of input.split(",")) {
    // A linear scan of the dictionary for every word: O(d) each time.
    let index = dictionary.indexOf(word);
    if (index === -1) {
      index = dictionary.length;
      dictionary.push(word);
    }
    indices.push(index);
  }
  return dictionary.join(",") + ":" + indices.join(",");
}

export function decode(compressed) {
  if (compressed === "") return "";
  const [dictionaryPart, indexPart] = compressed.split(":");
  const dictionary = dictionaryPart.split(",");
  return indexPart
    .split(",")
    .map((index) => dictionary[Number(index)])
    .join(",");
}
