import * as solution from "./solution";

type ListNode = { val: number; next: ListNode | null };

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

// Builds the list, swaps, and reads it back as vals. Besides the vals it checks
// that the original nodes were relinked: none made, none changed, and the
// nodes themselves (not just their vals) are in the swapped order.
function swapped(vals: number[], k: number): () => unknown {
  return () => {
    const originals: ListNode[] = vals.map((val) => ({ val, next: null }));
    originals.forEach((node, i) => (node.next = originals[i + 1] ?? null));

    const head = solution.swapKthWithHead(originals[0], k) as ListNode | null;

    const seen: ListNode[] = [];
    for (let node = head; node !== null && node !== undefined; node = node.next) {
      seen.push(node);
      if (seen.length > vals.length) return "the list loops back on itself";
    }
    if (originals.some((node, i) => node.val !== vals[i])) return "values were swapped, not nodes";
    if (seen.some((node) => !originals.includes(node))) return "new nodes were made, not relinked";

    const order = originals.slice();
    const t = vals.length - k;
    [order[0], order[t]] = [order[t], order[0]];
    const result = seen.map((node) => node.val);
    const sameVals = show(result) === show(order.map((node) => node.val));
    if (sameVals && seen.some((node, i) => node !== order[i])) return "right vals, but the nodes did not move";
    return result;
  };
}

const ONE_TO_SIX = [1, 2, 3, 4, 5, 6];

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
  if (typeof solution.swapKthWithHead !== "function") throw new Error("__signature_mismatch__");
  return [
    ["k = 1 swaps the head with the tail", show([6, 2, 3, 4, 5, 1]), attempt(swapped(ONE_TO_SIX, 1))],
    ["k = 2 swaps the head with the second to last", show([5, 2, 3, 4, 1, 6]), attempt(swapped(ONE_TO_SIX, 2))],
    ["k = 5: the target is right after the head", show([2, 1, 3, 4, 5, 6]), attempt(swapped(ONE_TO_SIX, 5))],
    ["k = n: the target is the head, nothing changes", show(ONE_TO_SIX), attempt(swapped(ONE_TO_SIX, 6))],
    ["the middle of an odd length list", show([3, 2, 1, 4, 5]), attempt(swapped([1, 2, 3, 4, 5], 3))],
    ["a single node", show([7]), attempt(swapped([7], 1))],
    ["two nodes, k = 1", show([2, 1]), attempt(swapped([1, 2], 1))],
    ["two nodes, k = 2", show([1, 2]), attempt(swapped([1, 2], 2))],
    ["three nodes, k = 1", show([3, 2, 1]), attempt(swapped([1, 2, 3], 1))],
    ["three nodes, k = 2: the target is right after the head", show([2, 1, 3]), attempt(swapped([1, 2, 3], 2))],
    ["a longer list", show([8, 2, 3, 4, 5, 6, 7, 1, 9, 10]), attempt(swapped([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 3))],
    ["equal vals still have to move as nodes", show([4, 9, 4, 4]), attempt(swapped([4, 9, 4, 4], 1))],
      ["follow-up style: no Set, Map or array", show("none"), attempt(() => extraSpace(solution.swapKthWithHead))],
  ];
}
