function quote(text: string): string {
  let out = '"';
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    const code = text.charCodeAt(i);
    if (ch === '"' || ch === "\\") out += "\\" + ch;
    else if (ch === "\n") out += "\\n";
    else if (ch === "\r") out += "\\r";
    else if (ch === "\t") out += "\\t";
    else if (ch === "\b") out += "\\b";
    else if (ch === "\f") out += "\\f";
    else if (code < 0x20) out += "\\u" + code.toString(16).padStart(4, "0");
    else if (code >= 0xd800 && code <= 0xdbff) {
      const next = text.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        out += ch + text[i + 1];
        i++;
      } else out += "\\u" + code.toString(16);
    } else if (code >= 0xdc00 && code <= 0xdfff) out += "\\u" + code.toString(16);
    else out += ch;
  }
  return out + '"';
}

// One unit of work: write a value, write literal text, or leave an object
// (so the circular check knows it is no longer an ancestor).
type Task =
  | { kind: "value"; value: unknown }
  | { kind: "text"; text: string }
  | { kind: "leave"; object: object };

function resolve(value: unknown, key: string): unknown {
  if ((typeof value === "object" && value !== null) || typeof value === "bigint") {
    const toJSON = (value as { toJSON?: unknown }).toJSON;
    if (typeof toJSON === "function") return toJSON.call(value, key);
  }
  return value;
}

const skipped = (v: unknown) => v === undefined || typeof v === "function" || typeof v === "symbol";

export function stringify(input: unknown): string | undefined {
  const top = resolve(input, "");
  if (skipped(top)) return undefined;

  let out = "";
  const ancestors = new Set<object>();
  const stack: Task[] = [{ kind: "value", value: top }];
  while (stack.length > 0) {
    const task = stack.pop()!;
    if (task.kind === "text") {
      out += task.text;
      continue;
    }
    if (task.kind === "leave") {
      ancestors.delete(task.object);
      continue;
    }
    const value = task.value;
    if (value === null) out += "null";
    else if (typeof value === "boolean") out += String(value);
    else if (typeof value === "number") out += Number.isFinite(value) ? String(value) : "null";
    else if (typeof value === "string") out += quote(value);
    else if (typeof value === "bigint") throw new TypeError("Do not know how to serialize a BigInt");
    else {
      const object = value as object;
      if (ancestors.has(object)) throw new TypeError("Converting circular structure to JSON");
      ancestors.add(object);
      // Tasks run last-in first-out, so build them in reading order and push
      // them reversed.
      const tasks: Task[] = [];
      if (Array.isArray(object)) {
        tasks.push({ kind: "text", text: "[" });
        object.forEach((item, i) => {
          if (i > 0) tasks.push({ kind: "text", text: "," });
          const v = resolve(item, String(i));
          tasks.push(skipped(v) ? { kind: "text", text: "null" } : { kind: "value", value: v });
        });
        tasks.push({ kind: "text", text: "]" });
      } else {
        tasks.push({ kind: "text", text: "{" });
        let first = true;
        for (const [k, item] of Object.entries(object)) {
          const v = resolve(item, k);
          if (skipped(v)) continue;
          tasks.push({ kind: "text", text: (first ? "" : ",") + quote(k) + ":" });
          tasks.push({ kind: "value", value: v });
          first = false;
        }
        tasks.push({ kind: "text", text: "}" });
      }
      tasks.push({ kind: "leave", object });
      for (let i = tasks.length - 1; i >= 0; i--) stack.push(tasks[i]);
    }
  }
  return out;
}
