import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

const EXAMPLE = "USA,USA,USA,USA,Mexico,Canada,Mexico,Mexico,Mexico";

// Inputs that must come back exactly after encode then decode.
const ROUND_TRIPS: string[] = [
  EXAMPLE,
  "solo",
  "a,a,a,a",
  "x,y,z",
  "",
  "red,green,blue,cyan,magenta,red",
  "a,ab,a,abc,ab",
  "USA,usa,USA",
  "w0,w1,w2,w3,w4,w5,w6,w7,w8,w9,w10,w11,w10,w0",
];

export function run(): [string, string, string][] {
  if (typeof solution.encode !== "function") throw new Error("__signature_mismatch__");
  if (typeof solution.decode !== "function") throw new Error("__signature_mismatch__");
  const encode = (input: string) => () => solution.encode(input);
  const decode = (compressed: string) => () => solution.decode(compressed);
  return [
    ["encode the example", show("USA,Mexico,Canada:0,0,0,0,1,2,1,1,1"), attempt(encode(EXAMPLE))],
    ["decode the example", show(EXAMPLE), attempt(decode("USA,Mexico,Canada:0,0,0,0,1,2,1,1,1"))],
    ["encode one word", show("solo:0"), attempt(encode("solo"))],
    ["encode the same word every time", show("a:0,0,0"), attempt(encode("a,a,a"))],
    ["encode all different words", show("x,y,z:0,1,2"), attempt(encode("x,y,z"))],
    ["the dictionary is in order of first appearance, not sorted", show("pear,apple:0,1,0"), attempt(encode("pear,apple,pear"))],
    ["a word repeated far apart gets its first index back", show("red,green,blue,cyan:0,1,2,3,0"), attempt(encode("red,green,blue,cyan,red"))],
    ["words that are prefixes of each other stay apart", show("a,ab,abc:0,1,0,2,1"), attempt(encode("a,ab,a,abc,ab"))],
    ["an empty input encodes to an empty string", show(""), attempt(encode(""))],
    ["an empty string decodes to an empty input", show(""), attempt(decode(""))],
    ["decode an index with two digits", show("k,a,k"), attempt(decode("a,b,c,d,e,f,g,h,i,j,k:10,0,10"))],
    ["every input comes back exactly after a round trip", show(ROUND_TRIPS), attempt(() => ROUND_TRIPS.map((s) => solution.decode(solution.encode(s))))],
  ];
}
