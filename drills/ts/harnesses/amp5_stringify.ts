import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of stopping
// the whole run. Only the error's class is kept, so a TypeError matches a
// TypeError whatever its message.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return show({ throws: error instanceof Error ? error.constructor.name : typeof error });
  }
}

// Every expected value is what the real JSON.stringify returns for the case.
const sharedTwice = () => {
  const shared = { x: 1 };
  return [shared, shared, { again: shared }];
};
const selfReference = () => {
  const a: Record<string, unknown> = { name: "a" };
  a.self = a;
  return a;
};
const cycleThroughArray = () => {
  const list: unknown[] = [1];
  list.push({ back: list });
  return list;
};

export function run(): [string, string, string][] {
  if (typeof solution.stringify !== "function") throw new Error("__signature_mismatch__");
  return [
    ["null", show('null'), attempt(() => solution.stringify(null))],
    ["true and false", show('[true,false]'), attempt(() => solution.stringify([true, false]))],
    ["integers, decimals, negatives, -0", show('[0,42,-7,3.25,0,1e+21,1e-7]'), attempt(() => solution.stringify([0, 42, -7, 3.25, -0, 1e21, 1e-7]))],
    ["NaN and the infinities become null", show('[null,null,null]'), attempt(() => solution.stringify([NaN, Infinity, -Infinity]))],
    ["a plain string", show('"hello"'), attempt(() => solution.stringify("hello"))],
    ["quotes and backslashes are escaped", show('"say \\"hi\\" \\\\ bye"'), attempt(() => solution.stringify('say "hi" \\ bye'))],
    ["newline, tab, CR, backspace, form feed", show('"a\\nb\\tc\\rd\\be\\ff"'), attempt(() => solution.stringify("a\nb\tc\rd\be\ff"))],
    ["other control characters as \\u00XX", show('"\\u0000\\u0001\\u001f"'), attempt(() => solution.stringify("\u0000\u0001\u001f"))],
    ["unicode passes through", show('"café ünïcödé 日本 🎉"'), attempt(() => solution.stringify("café ünïcödé 日本 🎉"))],
    ["a lone surrogate is escaped", show('"bad \\ud800 pair \\udc00"'), attempt(() => solution.stringify("bad \ud800 pair \udc00"))],
    ["an empty object and array", show('[{},[]]'), attempt(() => solution.stringify([{}, []]))],
    ["nested arrays and objects", show('{"a":[1,[2,[3]]],"b":{"c":{"d":"e"}}}'), attempt(() => solution.stringify({ a: [1, [2, [3]]], b: { c: { d: "e" } } }))],
    ["keys are escaped too", show('{"qu\\"ote":1,"new\\nline":2}'), attempt(() => solution.stringify({ 'qu"ote': 1, "new\nline": 2 }))],
    ["undefined, functions, symbols dropped from objects", show('{"d":1}'), attempt(() => solution.stringify({ a: undefined, b: () => 1, c: Symbol("s"), d: 1 }))],
    ["undefined, functions, symbols are null in arrays", show('[null,null,null,1]'), attempt(() => solution.stringify([undefined, () => 1, Symbol("s"), 1]))],
    ["undefined at the top gives undefined", show(undefined), attempt(() => solution.stringify(undefined))],
    ["a function at the top gives undefined", show(undefined), attempt(() => solution.stringify(() => 1))],
    ["toJSON is used, Date has one", show('{"when":"2026-01-02T03:04:05.000Z"}'), attempt(() => solution.stringify({ when: new Date(Date.UTC(2026, 0, 2, 3, 4, 5)) }))],
    ["toJSON gets the key", show('{"k":"key:k","list":["key:0"]}'), attempt(() => solution.stringify({ k: { toJSON: (key: string) => "key:" + key }, list: [{ toJSON: (key: string) => "key:" + key }] }))],
    ["toJSON returning undefined drops the field", show('{"kept":1}'), attempt(() => solution.stringify({ gone: { toJSON: () => undefined }, kept: 1 }))],
    ["toJSON at the top gets the empty key", show('"top[]"'), attempt(() => solution.stringify({ toJSON: (key: string) => `top[${key}]` }))],
    ["the same object twice is not a cycle", show('[{"x":1},{"x":1},{"again":{"x":1}}]'), attempt(() => solution.stringify(sharedTwice()))],
    ["a circular reference throws TypeError", show({ throws: "TypeError" }), attempt(() => solution.stringify(selfReference()))],
    ["a cycle through an array throws TypeError", show({ throws: "TypeError" }), attempt(() => solution.stringify(cycleThroughArray()))],
    ["a BigInt throws TypeError", show({ throws: "TypeError" }), attempt(() => solution.stringify({ big: 10n }))],
    ["Map and Set have no own fields", show('[{},{}]'), attempt(() => solution.stringify([new Map([["a", 1]]), new Set([1])]))],
  ];
}
