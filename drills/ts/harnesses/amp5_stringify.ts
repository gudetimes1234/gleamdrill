import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// Every case is graded against the real JSON.stringify. A throw is shown as
// the error's class, so a TypeError matches a TypeError whatever its message.
function outcome(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `throws ${error instanceof Error ? error.constructor.name : typeof error}`;
  }
}

const same = (label: string, value: () => unknown): [string, string, string] => [
  label,
  outcome(() => JSON.stringify(value())),
  outcome(() => solution.stringify(value())),
];

export function run(): [string, string, string][] {
  if (typeof solution.stringify !== "function") throw new Error("__signature_mismatch__");
  return [
    same("null", () => null),
    same("true and false", () => [true, false]),
    same("integers, decimals, negatives, -0", () => [0, 42, -7, 3.25, -0, 1e21, 1e-7]),
    same("NaN and the infinities become null", () => [NaN, Infinity, -Infinity]),
    same("a plain string", () => "hello"),
    same("quotes and backslashes are escaped", () => 'say "hi" \\ bye'),
    same("newline, tab, CR, backspace, form feed", () => "a\nb\tc\rd\be\ff"),
    same("other control characters as \\u00XX", () => "\u0000\u0001\u001f"),
    same("unicode passes through", () => "café ünïcödé 日本 🎉"),
    same("a lone surrogate is escaped", () => "bad \ud800 pair \udc00"),
    same("an empty object and array", () => [{}, []]),
    same("nested arrays and objects", () => ({ a: [1, [2, [3]]], b: { c: { d: "e" } } })),
    same("keys are escaped too", () => ({ 'qu"ote': 1, "new\nline": 2 })),
    same("undefined, functions, symbols dropped from objects", () => ({ a: undefined, b: () => 1, c: Symbol("s"), d: 1 })),
    same("undefined, functions, symbols are null in arrays", () => [undefined, () => 1, Symbol("s"), 1]),
    same("undefined at the top gives undefined", () => undefined),
    same("a function at the top gives undefined", () => () => 1),
    same("toJSON is used, Date has one", () => ({ when: new Date(Date.UTC(2026, 0, 2, 3, 4, 5)) })),
    same("toJSON gets the key", () => ({ k: { toJSON: (key: string) => "key:" + key }, list: [{ toJSON: (key: string) => "key:" + key }] })),
    same("toJSON returning undefined drops the field", () => ({ gone: { toJSON: () => undefined }, kept: 1 })),
    same("toJSON at the top gets the empty key", () => ({ toJSON: (key: string) => `top[${key}]` })),
    same("the same object twice is not a cycle", () => {
      const shared = { x: 1 };
      return [shared, shared, { again: shared }];
    }),
    same("a circular reference throws TypeError", () => {
      const a: Record<string, unknown> = { name: "a" };
      a.self = a;
      return a;
    }),
    same("a cycle through an array throws TypeError", () => {
      const list: unknown[] = [1];
      list.push({ back: list });
      return list;
    }),
    same("a BigInt throws TypeError", () => ({ big: 10n })),
    same("Map and Set have no own fields", () => [new Map([["a", 1]]), new Set([1])]),
  ];
}
