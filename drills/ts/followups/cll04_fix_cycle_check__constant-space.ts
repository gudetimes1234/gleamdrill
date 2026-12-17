import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run: in a fix-and-finish drill the crash is the clue.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// pos is the index the tail links back to, or null for a list that ends.
const chain = (values: number[], pos: number | null) => {
  const nodes = values.map((value) => new solution.ListNode(value));
  nodes.forEach((node: any, i: number) => {
    node.next = i + 1 < nodes.length ? nodes[i + 1] : null;
  });
  if (nodes.length > 0 && pos !== null) (nodes[nodes.length - 1] as any).next = nodes[pos];
  return nodes.length > 0 ? nodes[0] : null;
};

// --- follow-up style checks ---------------------------------------------------
// Inlined: the app copies this one file next to the solution and runs it. The
// checks read the function's own code with its comments taken out. Bun and
// Node print a function back a little differently, so the patterns are loose.
const source = (f: unknown): string =>
  String(f)
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/\/\/.*$/gm, "");

const LOOP = /\bfor\s*\(|\bwhile\s*\(|\bdo\s*\{/;

// Where `name(` is called: not `.name(`, and not a `function name(` header.
const callsTo = (src: string, name: string): number[] => {
  const found: number[] = [];
  for (const m of src.matchAll(new RegExp(`(^|[^\\w$.])${name.replace(/\$/g, "\\$")}\\s*\\(`, "g"))) {
    const at = m.index! + m[1].length;
    if (!/\bfunction\s*$/.test(src.slice(0, at))) found.push(at);
  }
  return found;
};

// The functions that recurse: the exported one if it calls itself, and any
// helper declared inside it that is called more than once (once to start it,
// then by itself).
const recursing = (src: string, name: string): string[] => {
  const helpers = [...src.matchAll(/\bfunction\s+([\w$]+)|\b(?:const|let|var)\s+([\w$]+)\s*=\s*(?:function\b|\([^()]*\)\s*=>|[\w$]+\s*=>)/g)]
    .map((m) => m[1] ?? m[2])
    .filter((helper) => helper !== name);
  return [
    ...(callsTo(src, name).length >= 1 ? [name] : []),
    ...helpers.filter((helper) => callsTo(src, helper).length >= 2),
  ];
};

// "yes", or what stops the function counting as recursive.
function recursion(f: unknown, name: string): string {
  const src = source(f);
  if (LOOP.test(src)) return "it has a loop";
  if (recursing(src, name).length === 0) return "it never calls itself";
  return "yes";
}

// "yes" when every recursive call is returned directly (`return f(...)`,
// then `;`, a line end or `}`) and there are no loops. A default
// accumulator parameter or a helper declared inside is fine.
function tailOnly(f: unknown, name: string): string {
  const src = source(f);
  if (LOOP.test(src)) return "it has a loop";
  const names = recursing(src, name);
  if (names.length === 0) return "it never calls itself";
  for (const callee of names) {
    for (const at of callsTo(src, callee)) {
      if (!/(\breturn|=>)\s*$/.test(src.slice(0, at))) return `a call to ${callee} is not returned directly`;
      let depth = 0;
      let end = -1;
      for (let i = src.indexOf("(", at); i < src.length; i++) {
        if (src[i] === "(") depth++;
        else if (src[i] === ")" && --depth === 0) {
          end = i;
          break;
        }
      }
      if (end < 0 || !/^[ \t]*(;|\r?\n|\}|$)/.test(src.slice(end + 1))) {
        return `something is still done after a call to ${callee} returns`;
      }
    }
  }
  return "yes";
}

// "none", or the first thing found that takes memory growing with the input.
// A swap written as [a, b] = [b, a] is fine.
function extraSpace(f: unknown): string {
  const src = source(f).replace(/\[[^[\]]*\]\s*=\s*\[[^[\]]*\]/g, "swap");
  const checks: [RegExp, string][] = [
    [/\bnew\s+Set\b/, "a Set"],
    [/\bnew\s+Map\b/, "a Map"],
    [/\bnew\s+Array\b|\bArray\.(from|of)\b/, "a new array"],
    [/\.(push|unshift|concat|map|filter|slice|splice|split)\s*\(/, "an array built with a method"],
    [/(^|[=(,:?{;&|!]|=>|\breturn|\byield)\s*\[\s*[^\s\]]/m, "an array literal"],
  ];
  for (const [pattern, what] of checks) if (pattern.test(src)) return `uses ${what}`;
  return "none";
}

export function run(): [string, string, string][] {
  if (typeof solution.hasCycle !== "function" || typeof solution.ListNode !== "function") throw new Error("__signature_mismatch__");
  const check = (values: number[], pos: number | null) => attempt(() => solution.hasCycle(chain(values, pos)));
  return [
    ["hasCycle([3,2,0,-4], tail -> index 1)", show(true), check([3, 2, 0, -4], 1)],
    ["hasCycle([1,2], tail -> index 0)", show(true), check([1, 2], 0)],
    ["hasCycle([1], tail -> index 0) -- a node pointing at itself", show(true), check([1], 0)],
    ["hasCycle([]) -- an empty list", show(false), check([], null)],
    ["hasCycle([1,2], no cycle)", show(false), check([1, 2], null)],
    ["hasCycle([1], no cycle)", show(false), check([1], null)],
    ["hasCycle([1,2,3], no cycle) -- an odd length", show(false), check([1, 2, 3], null)],
    ["hasCycle([1,1,1,1], no cycle) -- repeated values are not a loop", show(false), check([1, 1, 1, 1], null)],
      ["follow-up style: no Set, Map or array", show("none"), attempt(() => extraSpace(solution.hasCycle))],
  ];
}
